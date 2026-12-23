#!/usr/bin/env python3
"""Bridge a real Zigbee2MQTT PIR event into the Ubi Health Firestore flow.

The bridge subscribes to one Zigbee2MQTT device topic and accepts only a new
``occupancy: true`` transition. By default it only prints a preview. Use
``--commit`` to write the audit event, and ``--create-prompts`` when the event
should also become a pending Flutter sensor question.

This sensor is binary PIR hardware, not an activity-recognition model. The
required Firestore ``confidence`` value therefore describes the direct binary
sensor state and must not be interpreted as confidence in an ADL label.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any

try:
    from .firestore_fake_sensor_publisher import (
        DEFAULT_PROJECT_ID,
        FirestoreWrite,
        commit_writes,
        connect_firestore,
    )
except ImportError:  # Direct execution from the repository root.
    from firestore_fake_sensor_publisher import (
        DEFAULT_PROJECT_ID,
        FirestoreWrite,
        commit_writes,
        connect_firestore,
    )


DEFAULT_TOPIC = "zigbee2mqtt/living_room_motion_01"


@dataclass(frozen=True)
class MotionEvent:
    event_id: str
    sensor_id: str
    mqtt_topic: str
    detected_at: datetime
    payload: dict[str, Any]


@dataclass(frozen=True)
class ProcessingOutcome:
    event: MotionEvent | None
    reason: str


class MotionEventProcessor:
    """Turn MQTT state updates into de-duplicated PIR rising-edge events."""

    def __init__(self, sensor_id: str, cooldown: timedelta) -> None:
        if cooldown < timedelta(0):
            raise ValueError("cooldown cannot be negative")
        self.sensor_id = sensor_id
        self.cooldown = cooldown
        self._occupancy = False
        self._last_event_at: datetime | None = None

    def process(
        self,
        topic: str,
        payload: bytes | str,
        *,
        received_at: datetime,
        retained: bool = False,
    ) -> ProcessingOutcome:
        if received_at.tzinfo is None:
            raise ValueError("received_at must include a timezone")
        if retained:
            return ProcessingOutcome(None, "retained_message")
        try:
            decoded = payload.decode("utf-8") if isinstance(payload, bytes) else payload
            data = json.loads(decoded)
        except (UnicodeDecodeError, json.JSONDecodeError):
            return ProcessingOutcome(None, "invalid_json")
        if not isinstance(data, dict):
            return ProcessingOutcome(None, "payload_not_object")

        occupancy = data.get("occupancy")
        if occupancy is False:
            self._occupancy = False
            return ProcessingOutcome(None, "occupancy_cleared")
        if occupancy is not True:
            return ProcessingOutcome(None, "no_occupancy_state")
        if self._occupancy:
            return ProcessingOutcome(None, "duplicate_occupied_state")
        self._occupancy = True
        if (
            self._last_event_at is not None
            and received_at - self._last_event_at < self.cooldown
        ):
            return ProcessingOutcome(None, "cooldown")

        canonical = json.dumps(data, sort_keys=True, separators=(",", ":"))
        digest = hashlib.sha256(
            f"{topic}|{received_at.isoformat()}|{canonical}".encode("utf-8")
        ).hexdigest()[:10]
        timestamp = received_at.astimezone(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
        event = MotionEvent(
            event_id=f"zigbee-{self.sensor_id}-{timestamp}-{digest}",
            sensor_id=self.sensor_id,
            mqtt_topic=topic,
            detected_at=received_at,
            payload=data,
        )
        self._last_event_at = received_at
        return ProcessingOutcome(event, "accepted_motion_rising_edge")


def build_motion_writes(
    participant_uid: str,
    event: MotionEvent,
    *,
    create_prompt: bool,
    activity_code: str,
    activity_label: str,
    prompt_lifetime: timedelta,
) -> list[FirestoreWrite]:
    created_at = datetime.now(timezone.utc)
    expires_at = created_at + prompt_lifetime
    confidence = 1.0
    model_version = "ZIGBEE-PIR-DIRECT-1"
    selection_reason = "direct_pir_event" if create_prompt else "audit_only"
    common = {
        "activity_code": activity_code,
        "activity_label": activity_label,
        "confidence": confidence,
        "created_at": created_at,
        "detected_at": event.detected_at,
        "expires_at": expires_at,
        "model_version": model_version,
        "selected_for_question": create_prompt,
        "selection_reason": selection_reason,
        "status": "pending" if create_prompt else "observed",
    }
    audit = {
        **common,
        "participant_uid": participant_uid,
        "sensor_event_id": event.event_id,
        "sensor_id": event.sensor_id,
        "mqtt_topic": event.mqtt_topic,
        "source": "real_zigbee_pir",
        "confidence_semantics": "binary_sensor_state_not_activity_probability",
        "raw_payload": event.payload,
    }
    writes = [
        FirestoreWrite(
            path=(
                "sensor_model_audit",
                participant_uid,
                "events",
                event.event_id,
            ),
            data=audit,
        )
    ]
    if create_prompt:
        writes.append(
            FirestoreWrite(
                path=(
                    "sensor_prompt_inbox",
                    participant_uid,
                    "prompts",
                    event.event_id,
                ),
                data=common,
            )
        )
    return writes


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--participant-uid", required=True)
    parser.add_argument("--project-id", default=DEFAULT_PROJECT_ID)
    parser.add_argument("--service-account", type=Path)
    parser.add_argument("--mqtt-host", default="127.0.0.1")
    parser.add_argument("--mqtt-port", type=int, default=1883)
    parser.add_argument("--mqtt-user")
    parser.add_argument(
        "--mqtt-password-env",
        default="MQTT_PASSWORD",
        help="Environment variable containing the MQTT password.",
    )
    parser.add_argument("--topic", default=DEFAULT_TOPIC)
    parser.add_argument("--sensor-id", default="living_room_motion_01")
    parser.add_argument("--activity-code", default="living_room_motion")
    parser.add_argument("--activity-label", default="movement in the living room")
    parser.add_argument("--cooldown-seconds", type=int, default=300)
    parser.add_argument("--expires-minutes", type=int, default=30)
    parser.add_argument(
        "--create-prompts",
        action="store_true",
        help="Also create a pending Flutter question for each accepted event.",
    )
    parser.add_argument(
        "--commit",
        action="store_true",
        help="Write to Firestore. Otherwise accepted events are previewed only.",
    )
    parser.add_argument(
        "--max-events",
        type=int,
        default=0,
        help="Stop after this many accepted motion events; 0 runs forever.",
    )
    args = parser.parse_args()
    if not 1 <= args.mqtt_port <= 65535:
        parser.error("mqtt-port must be between 1 and 65535")
    if args.cooldown_seconds < 0:
        parser.error("cooldown-seconds cannot be negative")
    if args.expires_minutes < 1:
        parser.error("expires-minutes must be at least 1")
    if args.max_events < 0:
        parser.error("max-events cannot be negative")
    return args


def main() -> None:
    args = parse_args()
    try:
        import paho.mqtt.client as mqtt
    except ImportError as exc:
        raise SystemExit(
            "paho-mqtt is not installed. Run: python3 -m pip install -r "
            "tools/requirements-zigbee-bridge.txt"
        ) from exc

    try:
        database = (
            connect_firestore(args.project_id, args.service_account)
            if args.commit
            else None
        )
    except RuntimeError as exc:
        raise SystemExit(str(exc)) from exc
    processor = MotionEventProcessor(
        args.sensor_id,
        timedelta(seconds=args.cooldown_seconds),
    )
    accepted_count = 0

    def on_connect(
        client: Any,
        _userdata: Any,
        _flags: Any,
        reason_code: Any,
        _properties: Any,
    ) -> None:
        if reason_code != 0:
            print(f"MQTT connection failed: {reason_code}", flush=True)
            return
        client.subscribe(args.topic, qos=1)
        print(
            f"Connected to mqtt://{args.mqtt_host}:{args.mqtt_port}; "
            f"subscribed to {args.topic}",
            flush=True,
        )

    def on_message(client: Any, _userdata: Any, message: Any) -> None:
        nonlocal accepted_count
        outcome = processor.process(
            message.topic,
            message.payload,
            received_at=datetime.now().astimezone(),
            retained=bool(message.retain),
        )
        if outcome.event is None:
            print(f"Ignored {message.topic}: {outcome.reason}", flush=True)
            return
        writes = build_motion_writes(
            args.participant_uid,
            outcome.event,
            create_prompt=args.create_prompts,
            activity_code=args.activity_code,
            activity_label=args.activity_label,
            prompt_lifetime=timedelta(minutes=args.expires_minutes),
        )
        preview = {
            "mode": "commit" if args.commit else "preview",
            "event_id": outcome.event.event_id,
            "detected_at": outcome.event.detected_at.isoformat(),
            "occupancy": outcome.event.payload.get("occupancy"),
            "battery": outcome.event.payload.get("battery"),
            "linkquality": outcome.event.payload.get("linkquality"),
            "planned_paths": ["/".join(write.path) for write in writes],
        }
        print(json.dumps(preview, ensure_ascii=False, indent=2), flush=True)
        if database is not None:
            count = commit_writes(database, writes)
            print(f"Committed {count} Firestore document(s).", flush=True)
        accepted_count += 1
        if args.max_events and accepted_count >= args.max_events:
            client.disconnect()

    client = mqtt.Client(
        mqtt.CallbackAPIVersion.VERSION2,
        client_id=f"ubi-health-zigbee-bridge-{os.getpid()}",
    )
    if args.mqtt_user:
        client.username_pw_set(
            args.mqtt_user,
            os.environ.get(args.mqtt_password_env),
        )
    client.on_connect = on_connect
    client.on_message = on_message
    print(
        "Starting in "
        + ("COMMIT" if args.commit else "PREVIEW")
        + (" + PROMPT" if args.create_prompts else " + AUDIT-ONLY")
        + " mode. Press Ctrl-C to stop.",
        flush=True,
    )
    try:
        client.connect(args.mqtt_host, args.mqtt_port, keepalive=60)
        client.loop_forever()
    except KeyboardInterrupt:
        print("\nStopping bridge.", flush=True)
    except OSError as exc:
        raise SystemExit(
            f"Cannot connect to MQTT at {args.mqtt_host}:{args.mqtt_port}. "
            f"Start the broker first. ({exc})"
        ) from exc
    finally:
        client.disconnect()


if __name__ == "__main__":
    main()
