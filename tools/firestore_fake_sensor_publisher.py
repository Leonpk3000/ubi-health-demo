#!/usr/bin/env python3
"""Publish deterministic fake sensor/model decisions to Cloud Firestore.

The default mode is a read-only preview. Pass ``--commit`` only after checking
the participant UID and selected questions printed by the preview.
"""

from __future__ import annotations

import argparse
import json
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from typing import Any, Iterable

try:
    from .fake_sensor_server import GenerationConfig, generate_fake_events
except ImportError:  # Direct execution: python3 tools/firestore_fake_sensor_publisher.py
    from fake_sensor_server import GenerationConfig, generate_fake_events


DEFAULT_PROJECT_ID = "demo-ubi-health"


@dataclass(frozen=True)
class FirestoreWrite:
    """One document write represented without importing the Admin SDK."""

    path: tuple[str, ...]
    data: dict[str, Any]


def _timestamp(value: Any, field_name: str) -> datetime:
    if isinstance(value, datetime):
        parsed = value
    elif isinstance(value, str):
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    else:
        raise ValueError(f"{field_name} must be an ISO timestamp")
    if parsed.tzinfo is None:
        raise ValueError(f"{field_name} must include a timezone")
    return parsed


def prompt_document(event: dict[str, Any]) -> dict[str, Any]:
    """Return exactly the participant-inbox fields consumed by Flutter."""
    return {
        "activity_code": event["activity_code"],
        "activity_label": event["activity_label"],
        "confidence": float(event["confidence"]),
        "created_at": _timestamp(event["created_at"], "created_at"),
        "detected_at": _timestamp(event["detected_at"], "detected_at"),
        "expires_at": _timestamp(event["expires_at"], "expires_at"),
        "model_version": event["model_version"],
        "selected_for_question": True,
        "selection_reason": event["selection_reason"],
        "status": "pending",
    }


def audit_document(
    event: dict[str, Any], participant_uid: str
) -> dict[str, Any]:
    """Return the researcher-only record for every model decision."""
    return {
        "participant_uid": participant_uid,
        "sensor_event_id": event["id"],
        "activity_code": event["activity_code"],
        "activity_label": event["activity_label"],
        "confidence": float(event["confidence"]),
        "created_at": _timestamp(event["created_at"], "created_at"),
        "detected_at": _timestamp(event["detected_at"], "detected_at"),
        "expires_at": _timestamp(event["expires_at"], "expires_at"),
        "model_version": event["model_version"],
        "selected_for_question": bool(event["selected_for_question"]),
        "selection_reason": event["selection_reason"],
        "status": event["status"],
        "source": event.get("source", "fake_sensor_model"),
    }


def build_writes(
    participant_uid: str,
    all_events: Iterable[dict[str, Any]],
    selected_events: Iterable[dict[str, Any]],
) -> list[FirestoreWrite]:
    """Build audit writes for all events and inbox writes for selected events."""
    writes: list[FirestoreWrite] = []
    for event in all_events:
        writes.append(
            FirestoreWrite(
                path=(
                    "sensor_model_audit",
                    participant_uid,
                    "events",
                    event["id"],
                ),
                data=audit_document(event, participant_uid),
            )
        )
    for event in selected_events:
        writes.append(
            FirestoreWrite(
                path=(
                    "sensor_prompt_inbox",
                    participant_uid,
                    "prompts",
                    event["id"],
                ),
                data=prompt_document(event),
            )
        )
    return writes


def _document_reference(database: Any, path: tuple[str, ...]) -> Any:
    if len(path) < 2 or len(path) % 2 != 0:
        raise ValueError(f"Invalid Firestore document path: {'/'.join(path)}")
    reference = database.collection(path[0]).document(path[1])
    for index in range(2, len(path), 2):
        reference = reference.collection(path[index]).document(path[index + 1])
    return reference


def commit_writes(database: Any, writes: Iterable[FirestoreWrite]) -> int:
    """Commit one atomic batch and return its document count."""
    planned = list(writes)
    if not planned:
        return 0
    if len(planned) > 500:
        raise ValueError("Firestore batches support at most 500 writes")
    batch = database.batch()
    for write in planned:
        batch.set(_document_reference(database, write.path), write.data)
    batch.commit()
    return len(planned)


def batch_notification_payload(
    selected_events: Iterable[dict[str, Any]],
) -> dict[str, Any]:
    """Build one non-sensitive wake-up notification for the selected batch."""
    selected = list(selected_events)
    if not selected:
        raise ValueError("Cannot notify for an empty prompt batch")
    count = len(selected)
    return {
        "title": "Ubi Health · Sensor Check-in",
        "body": (
            "One sensor check-in is ready."
            if count == 1
            else f"{count} sensor check-ins are ready."
        ),
        "data": {
            "type": "sensor_prompt_batch",
            "question_count": str(count),
            "first_prompt_id": str(selected[0]["id"]),
        },
    }


def send_batch_notification(
    database: Any,
    participant_uid: str,
    selected_events: Iterable[dict[str, Any]],
    *,
    dry_run: bool = False,
) -> str:
    """Send one FCM wake-up after all selected prompt documents exist."""
    try:
        from firebase_admin import messaging
    except ImportError as exc:
        raise RuntimeError(
            "firebase-admin is not installed. Run: "
            "python3 -m pip install -r tools/requirements-firestore.txt"
        ) from exc

    registration = (
        database.collection("participant_devices")
        .document(participant_uid)
        .collection("registrations")
        .document("current")
        .get()
    )
    registration_data = registration.to_dict() if registration.exists else None
    token = (registration_data or {}).get("fcm_token")
    if not isinstance(token, str) or not token:
        raise RuntimeError(
            "No FCM token found at participant_devices/"
            f"{participant_uid}/registrations/current. Open Ubi Health, "
            "enable notifications, and verify the device registration first."
        )

    payload = batch_notification_payload(selected_events)
    message = messaging.Message(
        notification=messaging.Notification(
            title=payload["title"],
            body=payload["body"],
        ),
        data=payload["data"],
        android=messaging.AndroidConfig(
            notification=messaging.AndroidNotification(
                channel_id="ema_checkins",
            ),
        ),
        apns=messaging.APNSConfig(
            payload=messaging.APNSPayload(
                aps=messaging.Aps(sound="default"),
            ),
        ),
        token=token,
    )
    return messaging.send(message, dry_run=dry_run)


def connect_firestore(project_id: str, service_account: Path | None) -> Any:
    """Create an Admin SDK Firestore client using explicit credentials or ADC."""
    try:
        import firebase_admin
        from firebase_admin import credentials, firestore
    except ImportError as exc:
        raise RuntimeError(
            "firebase-admin is not installed. Run: "
            "python3 -m pip install -r tools/requirements-firestore.txt"
        ) from exc

    try:
        app = firebase_admin.get_app()
    except ValueError:
        credential = (
            credentials.Certificate(str(service_account))
            if service_account is not None
            else credentials.ApplicationDefault()
        )
        app = firebase_admin.initialize_app(
            credential,
            options={"projectId": project_id},
        )
    try:
        return firestore.client(app=app)
    except Exception as exc:
        if exc.__class__.__name__ == "DefaultCredentialsError":
            raise RuntimeError(
                "Firebase credentials were not found. Pass "
                "--service-account /absolute/path/to/firebase-adminsdk.json "
                "or configure Google Application Default Credentials."
            ) from exc
        raise


def _preview_value(value: Any) -> Any:
    if isinstance(value, datetime):
        return value.isoformat()
    return value


def print_preview(
    participant_uid: str,
    all_events: list[dict[str, Any]],
    selected_events: list[dict[str, Any]],
    writes: list[FirestoreWrite],
) -> None:
    selected_ids = {event["id"] for event in selected_events}
    summary = {
        "mode": "preview",
        "participant_uid": participant_uid,
        "generated_events": len(all_events),
        "selected_questions": len(selected_events),
        "planned_writes": len(writes),
        "events": [
            {
                "event_id": event["id"],
                "activity_code": event["activity_code"],
                "confidence": event["confidence"],
                "detected_at": event["detected_at"],
                "selected": event["id"] in selected_ids,
                "reason": event["selection_reason"],
            }
            for event in all_events
        ],
        "selected_prompt_paths": [
            "/".join(write.path)
            for write in writes
            if write.path[0] == "sensor_prompt_inbox"
        ],
    }
    print(json.dumps(summary, indent=2, ensure_ascii=False, default=_preview_value))


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--participant-uid", required=True)
    parser.add_argument("--project-id", default=DEFAULT_PROJECT_ID)
    parser.add_argument("--seed", type=int, default=20261023)
    parser.add_argument("--min-confidence", type=float, default=0.50)
    parser.add_argument("--max-confidence", type=float, default=0.85)
    parser.add_argument("--daily-cap", type=int, default=5)
    parser.add_argument("--model-version", default="VIBRATION-FAKE-1")
    parser.add_argument(
        "--audit-only",
        action="store_true",
        help="Write model events for EOD testing without creating immediate prompts.",
    )
    parser.add_argument(
        "--now",
        help="Optional timezone-aware ISO time for a reproducible preview.",
    )
    parser.add_argument(
        "--service-account",
        type=Path,
        help="Local service-account JSON. Never add this file to the project.",
    )
    parser.add_argument(
        "--commit",
        action="store_true",
        help="Write to Firestore. Without this flag the command only previews.",
    )
    parser.add_argument(
        "--send-notification",
        action="store_true",
        help=(
            "After committing prompts, send one FCM notification for the "
            "whole selected batch."
        ),
    )
    parser.add_argument(
        "--fcm-dry-run",
        action="store_true",
        help="Validate the FCM message without delivering it.",
    )
    args = parser.parse_args()
    if not 0 <= args.min_confidence <= args.max_confidence <= 1:
        parser.error("confidence values must satisfy 0 <= min <= max <= 1")
    if args.daily_cap < 1:
        parser.error("daily-cap must be at least 1")
    if args.send_notification and not args.commit:
        parser.error("--send-notification requires --commit")
    if args.audit_only and args.send_notification:
        parser.error("--audit-only cannot be used with --send-notification")
    if args.fcm_dry_run and not args.send_notification:
        parser.error("--fcm-dry-run requires --send-notification")
    if args.now:
        parsed = datetime.fromisoformat(args.now.replace("Z", "+00:00"))
        if parsed.tzinfo is None:
            parser.error("--now must include a timezone, such as -05:00 or Z")
        args.now = parsed
    return args


def main() -> None:
    args = parse_args()
    config = GenerationConfig(
        participant_id=args.participant_uid,
        seed=args.seed,
        minimum_confidence=args.min_confidence,
        maximum_confidence=args.max_confidence,
        daily_cap=args.daily_cap,
        model_version=args.model_version,
    )
    all_events, selected_events = generate_fake_events(config, now=args.now)
    if args.audit_only:
        all_events = [
            {
                **event,
                "id": f"eod-{event['id']}",
                "selected_for_question": False,
                "selection_reason": "audit_only",
                "status": "observed",
            }
            for event in all_events
        ]
        selected_events = []
    writes = build_writes(args.participant_uid, all_events, selected_events)
    print_preview(args.participant_uid, all_events, selected_events, writes)

    if not args.commit:
        print("\nPreview only. Add --commit after checking the participant UID.")
        return

    database = connect_firestore(args.project_id, args.service_account)
    count = commit_writes(database, writes)
    print(
        f"\nCommitted {count} documents: {len(all_events)} audit events and "
        f"{len(selected_events)} participant prompts."
    )
    if args.send_notification:
        message_id = send_batch_notification(
            database,
            args.participant_uid,
            selected_events,
            dry_run=args.fcm_dry_run,
        )
        mode = "validated" if args.fcm_dry_run else "sent"
        print(
            f"FCM batch notification {mode} for {len(selected_events)} "
            f"questions. Message ID: {message_id}"
        )


if __name__ == "__main__":
    main()
