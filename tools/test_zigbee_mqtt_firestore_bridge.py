import json
import unittest
from datetime import datetime, timedelta, timezone

from tools.zigbee_mqtt_firestore_bridge import (
    MotionEventProcessor,
    build_motion_writes,
)


class ZigbeeMqttFirestoreBridgeTests(unittest.TestCase):
    def setUp(self) -> None:
        self.start = datetime(2026, 11, 5, 10, tzinfo=timezone.utc)
        self.processor = MotionEventProcessor(
            "living_room_motion_01",
            timedelta(minutes=5),
        )

    def test_accepts_only_new_non_retained_motion_rising_edge(self) -> None:
        topic = "zigbee2mqtt/living_room_motion_01"
        retained = self.processor.process(
            topic,
            json.dumps({"occupancy": True}),
            received_at=self.start,
            retained=True,
        )
        first = self.processor.process(
            topic,
            json.dumps({"occupancy": True, "battery": 100}),
            received_at=self.start,
        )
        duplicate = self.processor.process(
            topic,
            json.dumps({"occupancy": True, "battery": 100}),
            received_at=self.start + timedelta(seconds=10),
        )

        self.assertEqual(retained.reason, "retained_message")
        self.assertIsNotNone(first.event)
        self.assertEqual(duplicate.reason, "duplicate_occupied_state")

    def test_applies_cooldown_after_occupancy_clears(self) -> None:
        topic = "zigbee2mqtt/living_room_motion_01"
        first = self.processor.process(
            topic,
            '{"occupancy": true}',
            received_at=self.start,
        )
        self.processor.process(
            topic,
            '{"occupancy": false}',
            received_at=self.start + timedelta(minutes=1),
        )
        too_soon = self.processor.process(
            topic,
            '{"occupancy": true}',
            received_at=self.start + timedelta(minutes=2),
        )
        self.processor.process(
            topic,
            '{"occupancy": false}',
            received_at=self.start + timedelta(minutes=3),
        )
        later = self.processor.process(
            topic,
            '{"occupancy": true}',
            received_at=self.start + timedelta(minutes=6),
        )

        self.assertIsNotNone(first.event)
        self.assertEqual(too_soon.reason, "cooldown")
        self.assertIsNotNone(later.event)

    def test_builds_audit_and_optional_participant_prompt(self) -> None:
        outcome = self.processor.process(
            "zigbee2mqtt/living_room_motion_01",
            '{"occupancy": true, "battery": 100, "linkquality": 255}',
            received_at=self.start,
        )
        writes = build_motion_writes(
            "participant-uid",
            outcome.event,
            create_prompt=True,
            activity_code="living_room_motion",
            activity_label="movement in the living room",
            prompt_lifetime=timedelta(minutes=30),
        )

        self.assertEqual(len(writes), 2)
        self.assertEqual(writes[0].path[0], "sensor_model_audit")
        self.assertEqual(writes[1].path[0], "sensor_prompt_inbox")
        self.assertEqual(writes[1].data["status"], "pending")
        self.assertEqual(writes[1].data["confidence"], 1.0)
        self.assertEqual(
            writes[0].data["confidence_semantics"],
            "binary_sensor_state_not_activity_probability",
        )


if __name__ == "__main__":
    unittest.main()
