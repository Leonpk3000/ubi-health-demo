import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path

from tools.fake_sensor_server import (
    FakeSensorState,
    GenerationConfig,
    generate_fake_events,
)


class FakeSensorServerTests(unittest.TestCase):
    def setUp(self) -> None:
        self.config = GenerationConfig(
            participant_id="P-TEST",
            seed=42,
            minimum_confidence=0.50,
            maximum_confidence=0.85,
            daily_cap=4,
        )

    def test_generation_is_deterministic_and_respects_selection_rules(self) -> None:
        now = datetime(2026, 10, 18, 20, tzinfo=timezone.utc)
        all_a, selected_a = generate_fake_events(self.config, now)
        all_b, selected_b = generate_fake_events(self.config, now)

        self.assertEqual(all_a, all_b)
        self.assertEqual(selected_a, selected_b)
        self.assertEqual(len(all_a), 10)
        self.assertLessEqual(len(selected_a), self.config.daily_cap)
        self.assertGreaterEqual(len(selected_a), 3)
        self.assertTrue(
            all(
                self.config.minimum_confidence
                <= item["confidence"]
                <= self.config.maximum_confidence
                for item in selected_a
            )
        )

    def test_answer_removes_prompt_and_validates_confirmed_time(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            state = FakeSensorState(self.config, Path(directory) / "responses.jsonl")
            prompt_id = state.pending()[0]["id"]
            with self.assertRaises(ValueError):
                state.answer(prompt_id, {"answer": "confirmed"})
            state.answer(
                prompt_id,
                {
                    "answer": "confirmed",
                    "reported_activity_at": "2026-10-18T12:30:00Z",
                },
            )
            self.assertNotIn(prompt_id, {item["id"] for item in state.pending()})
            self.assertTrue(state.response_log.exists())


if __name__ == "__main__":
    unittest.main()
