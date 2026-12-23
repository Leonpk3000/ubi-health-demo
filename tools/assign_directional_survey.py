#!/usr/bin/env python3
"""Publish an existing EOD question set and assign it to one participant."""

from __future__ import annotations

import argparse
from datetime import datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

import firebase_admin
from firebase_admin import credentials, firestore


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--service-account", required=True, type=Path)
    parser.add_argument("--study-id", required=True)
    parser.add_argument("--participant-uid", required=True)
    parser.add_argument("--participant-code", default="TEST-001")
    parser.add_argument("--timezone", default="America/Chicago")
    parser.add_argument("--commit", action="store_true")
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    firebase_admin.initialize_app(
        credentials.Certificate(str(args.service_account.expanduser().resolve()))
    )
    db = firestore.client()
    study = db.collection("studies").document(args.study_id)
    study_snapshot = study.get()
    if not study_snapshot.exists:
        raise SystemExit(f"Study does not exist: {args.study_id}")

    study_data = study_snapshot.to_dict()
    question_docs = list(study.collection("question_bank").stream())
    active_questions = []
    for doc in question_docs:
        data = doc.to_dict()
        if data.get("active") is not True:
            continue
        active_questions.append(
            {
                "question_id": doc.id,
                "variable_name": data.get("variable_name", doc.id),
                "activity_code": data.get("activity_code", ""),
                "prompt": data.get("prompt", ""),
                "response_type": data.get("response_type", "time"),
                "display_order": len(active_questions),
            }
        )
    if not active_questions:
        raise SystemExit("No active questions are available in the study question bank.")

    owner_uid = study_data.get("owner_uid", "admin-script")
    survey = study.collection("surveys").document("end_of_day")
    version = survey.collection("versions").document()
    local_now = datetime.now(ZoneInfo(args.timezone))
    due_at = (local_now + timedelta(days=1)).replace(
        hour=23, minute=59, second=0, microsecond=0
    )
    due_key = due_at.strftime("%Y%m%d")
    assignment_id = f"{args.study_id}_{version.id}_{due_key}"
    assignment = (
        db.collection("participant_inboxes")
        .document(args.participant_uid)
        .collection("surveys")
        .document(assignment_id)
    )

    print(f"Study: {study_data.get('name', args.study_id)}")
    print(f"Participant: {args.participant_uid} ({args.participant_code})")
    print(f"Questions: {[q['variable_name'] for q in active_questions]}")
    print(f"Due: {due_at.isoformat()}")
    print(f"Assignment: {assignment.path}")
    if not args.commit:
        print("Preview only. Re-run with --commit to write these documents.")
        return

    batch = db.batch()
    batch.set(
        study.collection("participants").document(args.participant_uid),
        {
            "participant_code": args.participant_code,
            "display_name": "Directional survey test participant",
            "active": True,
            "added_by": owner_uid,
            "created_at": firestore.SERVER_TIMESTAMP,
            "updated_at": firestore.SERVER_TIMESTAMP,
        },
        merge=True,
    )
    batch.set(
        survey,
        {
            "name": "End of Day Survey",
            "survey_type": "end_of_day",
            "draft_question_ids": [q["question_id"] for q in active_questions],
            "draft_status": "published",
            "draft_revision": 1,
            "active_version_id": version.id,
            "published_by": owner_uid,
            "published_at": firestore.SERVER_TIMESTAMP,
            "updated_by": owner_uid,
            "updated_at": firestore.SERVER_TIMESTAMP,
        },
        merge=True,
    )
    batch.set(
        version,
        {
            "version_id": version.id,
            "survey_type": "end_of_day",
            "source_draft_revision": 1,
            "question_snapshots": active_questions,
            "published_by": owner_uid,
            "published_at": firestore.SERVER_TIMESTAMP,
        },
    )
    batch.set(
        assignment,
        {
            "study_id": args.study_id,
            "study_name": study_data.get("name", args.study_id),
            "survey_id": "end_of_day",
            "survey_version_id": version.id,
            "survey_name": "End of Day Survey",
            "question_snapshots": active_questions,
            "assigned_at": firestore.SERVER_TIMESTAMP,
            "assigned_by": owner_uid,
            "due_at": due_at,
            "status": "pending",
        },
    )
    batch.set(
        study.collection("audit_log").document(),
        {
            "action": "survey_assigned",
            "entity_type": "survey_version",
            "entity_id": version.id,
            "created_by": owner_uid,
            "created_at": firestore.SERVER_TIMESTAMP,
        },
    )
    batch.commit()
    print("Committed participant, published version, assignment, and audit record.")


if __name__ == "__main__":
    main()
