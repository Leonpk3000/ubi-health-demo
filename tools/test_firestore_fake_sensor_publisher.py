import unittest
from datetime import datetime, timezone

from tools.fake_sensor_server import GenerationConfig, generate_fake_events
from tools.firestore_fake_sensor_publisher import (
    batch_notification_payload,
    build_writes,
)


class FirestoreFakeSensorPublisherTests(unittest.TestCase):
    def test_builds_one_non_sensitive_notification_for_a_batch(self) -> None:
        payload = batch_notification_payload([
            {"id": "prompt-1", "activity_code": "eating"},
            {"id": "prompt-2", "activity_code": "bathing"},
        ])

        self.assertEqual(payload["body"], "2 sensor check-ins are ready.")
        self.assertEqual(payload["data"]["question_count"], "2")
        self.assertEqual(payload["data"]["first_prompt_id"], "prompt-1")
        self.assertNotIn("activity_code", payload["data"])

    def test_builds_complete_audit_and_selected_participant_inbox(self) -> None:
        participant_uid = "firebase-uid-test"
        config = GenerationConfig(
            participant_id=participant_uid,
            seed=20261023,
            minimum_confidence=0.50,
            maximum_confidence=0.85,
            daily_cap=5,
            model_version="VIBRATION-FAKE-1",
        )
        all_events, selected = generate_fake_events(
            config,
            now=datetime(2026, 10, 23, 20, 0, tzinfo=timezone.utc),
        )
        writes = build_writes(participant_uid, all_events, selected)

        audit = [w for w in writes if w.path[0] == "sensor_model_audit"]
        prompts = [w for w in writes if w.path[0] == "sensor_prompt_inbox"]

        self.assertEqual(len(all_events), 10)
        self.assertEqual(len(selected), 5)
        self.assertEqual(len(audit), 10)
        self.assertEqual(len(prompts), 5)
        self.assertEqual(
            sum(w.data["activity_code"] == "eating" for w in prompts),
            3,
        )
        self.assertTrue(all(w.data["status"] == "pending" for w in prompts))
        self.assertTrue(
            all(isinstance(w.data["detected_at"], datetime) for w in writes)
        )
        self.assertTrue(
            all(w.path[1] == participant_uid for w in writes)
        )


if __name__ == "__main__":
    unittest.main()
