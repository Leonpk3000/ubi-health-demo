#!/usr/bin/env python3
"""Local fake sensor/model service for Ubi Health dynamic-survey testing.

This service deliberately contains no real participant or sensor data. It
creates deterministic fake behavior classifications, keeps only the uncertain
ones, exposes them to Flutter, and records the participant's confirmations.
"""

from __future__ import annotations

import argparse
import json
import random
import threading
import uuid
from dataclasses import dataclass
from datetime import datetime, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import unquote, urlparse


ACTIVITIES = (
    ("opening_door", "opening or passing through a door", 0.32),
    ("eating", "eating a meal or snack", 0.58),
    ("bathing", "bathing or showering", 0.53),
    ("eating", "eating a meal or snack", 0.64),
    ("lying_on_sofa", "lying on the sofa", 0.68),
    ("taking_medication", "taking medication", 0.76),
    ("dressing", "getting dressed", 0.83),
    ("eating", "eating a meal or snack", 0.72),
    ("walking", "walking around your home", 0.95),
    ("housework", "doing housework or laundry", 0.89),
)


@dataclass(frozen=True)
class GenerationConfig:
    participant_id: str
    seed: int
    minimum_confidence: float
    maximum_confidence: float
    daily_cap: int
    model_version: str = "FAKE-ADL-MODEL-1"


def generate_fake_events(
    config: GenerationConfig, now: datetime | None = None
) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    """Return (all model outputs, selected uncertain survey prompts)."""
    now = (now or datetime.now().astimezone()).astimezone()
    rng = random.Random(f"{config.seed}:{config.participant_id}:{now.date()}")
    activities = list(ACTIVITIES)
    rng.shuffle(activities)

    earliest = now.replace(hour=0, minute=0, second=0, microsecond=0)
    elapsed_seconds = max(60, int((now - earliest).total_seconds()))
    all_events: list[dict[str, Any]] = []

    for index, (code, label, anchor) in enumerate(activities):
        detected_at = earliest + timedelta(
            seconds=rng.randint(30, max(30, elapsed_seconds))
        )
        confidence = min(0.99, max(0.01, anchor + rng.uniform(-0.015, 0.015)))
        event_id = (
            f"fake-{config.participant_id}-{now:%Y%m%d}-{index + 1:02d}-"
            f"{uuid.UUID(int=rng.getrandbits(128)).hex[:8]}"
        )
        all_events.append(
            {
                "id": event_id,
                "participant_id": config.participant_id,
                "activity_code": code,
                "activity_label": label,
                "confidence": round(confidence, 4),
                "detected_at": detected_at.isoformat(),
                "created_at": now.isoformat(),
                "expires_at": (now + timedelta(hours=24)).isoformat(),
                "model_version": config.model_version,
                "status": "candidate",
                "source": "fake_sensor_model",
            }
        )

    uncertain = [
        event
        for event in all_events
        if config.minimum_confidence
        <= event["confidence"]
        <= config.maximum_confidence
    ]
    # Lower confidence is prioritized when the daily burden cap is reached.
    uncertain.sort(key=lambda event: (event["confidence"], event["detected_at"]))
    selected = uncertain[: config.daily_cap]
    selected_ids = {event["id"] for event in selected}
    for event in all_events:
        is_selected = event["id"] in selected_ids
        event["status"] = "pending" if is_selected else "not_selected"
        event["selected_for_question"] = is_selected
        event["selection_reason"] = (
            "uncertain_confidence"
            if is_selected
            else "below_confidence_band"
            if event["confidence"] < config.minimum_confidence
            else "above_confidence_band"
            if event["confidence"] > config.maximum_confidence
            else "daily_question_cap"
        )
    selected.sort(key=lambda event: event["detected_at"])
    return all_events, selected


class FakeSensorState:
    def __init__(self, config: GenerationConfig, response_log: Path):
        self.config = config
        self.response_log = response_log
        self.lock = threading.Lock()
        self.all_events, self.selected = generate_fake_events(config)
        self.responses: dict[str, dict[str, Any]] = {}

    def pending(self) -> list[dict[str, Any]]:
        with self.lock:
            return [
                dict(event)
                for event in self.selected
                if event["id"] not in self.responses
            ]

    def answer(self, event_id: str, response: dict[str, Any]) -> None:
        with self.lock:
            valid_ids = {event["id"] for event in self.selected}
            if event_id not in valid_ids:
                raise KeyError(event_id)
            answer = response.get("answer")
            if answer not in {"confirmed", "rejected", "unsure"}:
                raise ValueError("answer must be confirmed, rejected, or unsure")
            reported_at = response.get("reported_activity_at")
            if answer == "confirmed" and not reported_at:
                raise ValueError("confirmed answers require reported_activity_at")
            stored = {
                **response,
                "prompt_id": event_id,
                "received_at": datetime.now().astimezone().isoformat(),
            }
            self.responses[event_id] = stored
            self.response_log.parent.mkdir(parents=True, exist_ok=True)
            with self.response_log.open("a", encoding="utf-8") as handle:
                handle.write(json.dumps(stored, ensure_ascii=False) + "\n")


class FakeSensorHandler(BaseHTTPRequestHandler):
    server_version = "UbiHealthFakeSensor/1.0"

    @property
    def state(self) -> FakeSensorState:
        return self.server.state  # type: ignore[attr-defined]

    def _send(self, status: int, payload: dict[str, Any]) -> None:
        encoded = json.dumps(payload, ensure_ascii=False, indent=2).encode("utf-8")
        self.send_response(status)
        self.send_header("content-type", "application/json; charset=utf-8")
        self.send_header("content-length", str(len(encoded)))
        self.send_header("access-control-allow-origin", "*")
        self.send_header("access-control-allow-methods", "GET, POST, OPTIONS")
        self.send_header("access-control-allow-headers", "content-type")
        self.end_headers()
        self.wfile.write(encoded)

    def do_OPTIONS(self) -> None:  # noqa: N802
        self._send(204, {})

    def do_GET(self) -> None:  # noqa: N802
        path = urlparse(self.path).path
        if path == "/health":
            self._send(200, {"status": "ok", "mode": "fake"})
            return
        if path == "/prompts":
            pending = self.state.pending()
            config = self.state.config
            self._send(
                200,
                {
                    "participant_id": config.participant_id,
                    "selection_rule": {
                        "minimum_confidence": config.minimum_confidence,
                        "maximum_confidence": config.maximum_confidence,
                        "daily_cap": config.daily_cap,
                    },
                    "prompts": pending,
                    "pending_count": len(pending),
                    "answered_count": len(self.state.responses),
                },
            )
            return
        if path == "/audit":
            self._send(
                200,
                {
                    "all_model_outputs": self.state.all_events,
                    "selected_prompt_ids": [
                        event["id"] for event in self.state.selected
                    ],
                    "responses": list(self.state.responses.values()),
                },
            )
            return
        self._send(404, {"error": "not_found"})

    def do_POST(self) -> None:  # noqa: N802
        path = urlparse(self.path).path
        prefix = "/responses/"
        if not path.startswith(prefix):
            self._send(404, {"error": "not_found"})
            return
        try:
            length = int(self.headers.get("content-length", "0"))
            if length <= 0 or length > 65536:
                raise ValueError("invalid request size")
            body = json.loads(self.rfile.read(length).decode("utf-8"))
            if not isinstance(body, dict):
                raise ValueError("response must be a JSON object")
            event_id = unquote(path[len(prefix) :])
            self.state.answer(event_id, body)
        except KeyError:
            self._send(404, {"error": "unknown_prompt"})
        except (ValueError, json.JSONDecodeError) as error:
            self._send(400, {"error": "invalid_response", "detail": str(error)})
        else:
            self._send(200, {"status": "answered", "prompt_id": event_id})

    def log_message(self, format: str, *args: Any) -> None:
        print(f"[{self.log_date_time_string()}] {format % args}")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--participant-id", default="P001")
    parser.add_argument("--seed", type=int, default=20261018)
    parser.add_argument("--min-confidence", type=float, default=0.50)
    parser.add_argument("--max-confidence", type=float, default=0.85)
    parser.add_argument("--daily-cap", type=int, default=5)
    parser.add_argument(
        "--response-log",
        type=Path,
        default=Path("/tmp/ubi_health_fake_sensor_responses.jsonl"),
    )
    args = parser.parse_args()
    if not 0 <= args.min_confidence <= args.max_confidence <= 1:
        parser.error("confidence values must satisfy 0 <= min <= max <= 1")
    if args.daily_cap < 1:
        parser.error("daily-cap must be at least 1")
    return args


def main() -> None:
    args = parse_args()
    config = GenerationConfig(
        participant_id=args.participant_id,
        seed=args.seed,
        minimum_confidence=args.min_confidence,
        maximum_confidence=args.max_confidence,
        daily_cap=args.daily_cap,
    )
    state = FakeSensorState(config, args.response_log)
    server = ThreadingHTTPServer((args.host, args.port), FakeSensorHandler)
    server.state = state  # type: ignore[attr-defined]
    print("Ubi Health fake sensor/model service")
    print(f"Participant: {config.participant_id}")
    print(
        f"Generated {len(state.all_events)} classifications; "
        f"selected {len(state.selected)} uncertain prompts."
    )
    for index, prompt in enumerate(state.selected, start=1):
        print(
            f"  {index}. {prompt['activity_label']} "
            f"(fake confidence={prompt['confidence']:.2f})"
        )
    print(f"Listening at http://{args.host}:{args.port}")
    print(f"Responses append to {args.response_log}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopped.")
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
