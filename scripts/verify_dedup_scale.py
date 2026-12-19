#!/usr/bin/env python3
"""Guard same-bucket event deduplication against quadratic deep comparison."""

from __future__ import annotations

import argparse
import copy
import json
import subprocess
import tempfile
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
SCENARIO = "same-bucket-wide-payload"
UNIQUE_EVENTS = 500
SHARED_FIELDS = 1_000
TIMEOUT_SECONDS = 20


def reverse_object_keys(value: Any) -> Any:
    if isinstance(value, dict):
        return {
            key: reverse_object_keys(value[key])
            for key in reversed(list(value))
        }
    if isinstance(value, list):
        return [reverse_object_keys(item) for item in value]
    return value


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()

    fields = [
        {"name": f"field_{index:04d}", "type": "LONG"}
        for index in range(SHARED_FIELDS)
    ]
    schema_url = (
        "https://openlineage.io/spec/facets/1-2-0/"
        "SchemaDatasetFacet.json#/$defs/SchemaDatasetFacet"
    )
    base = {
        "eventType": "OTHER",
        "eventTime": "2026-12-18T10:00:00Z",
        "producer": "https://example.com/producer",
        "schemaURL": (
            "https://openlineage.io/spec/2-0-2/"
            "OpenLineage.json#/$defs/RunEvent"
        ),
        "run": {
            "runId": "11111111-1111-4111-8111-111111111111",
        },
        "job": {"namespace": "dedup", "name": "wide"},
        "inputs": [
            {
                "namespace": "dedup",
                "name": "shared",
                "facets": {
                    "schema": {
                        "_producer": "https://example.com/producer",
                        "_schemaURL": schema_url,
                        "fields": fields,
                    }
                },
            }
        ],
    }
    events = []
    for index in range(UNIQUE_EVENTS):
        event = copy.deepcopy(base)
        event["job"]["x-update"] = index
        events.append(event)
    events.append(reverse_object_keys(events[0]))

    with tempfile.TemporaryDirectory(prefix="moonlineage-dedup-scale-") as temp:
        root = Path(temp)
        source = root / "events.ndjson"
        source.write_text(
            "\n".join(
                json.dumps(event, separators=(",", ":"))
                for event in events
            )
            + "\n",
            encoding="utf-8",
        )
        if not (15_000_000 < source.stat().st_size < 67_108_864):
            raise AssertionError(
                f"unexpected dedup fixture size: {source.stat().st_size}"
            )
        try:
            result = subprocess.run(
                [
                    args.moon,
                    "run",
                    "--release",
                    "cmd/main",
                    "--",
                    "validate-json",
                    str(source),
                ],
                cwd=ROOT,
                check=False,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=TIMEOUT_SECONDS,
            )
        except subprocess.TimeoutExpired as error:
            raise AssertionError(
                f"{SCENARIO}: exceeded {TIMEOUT_SECONDS}s dedup guard"
            ) from error
        if result.returncode != 0:
            raise AssertionError(
                f"{SCENARIO} failed:\n{result.stdout}\n{result.stderr}"
            )
        report = json.loads(result.stdout)
        expected = {
            "schema": "moonlineage.validation-report.v1",
            "valid": True,
            "input_events": UNIQUE_EVENTS + 1,
            "run_events": UNIQUE_EVENTS,
            "jobs": 1,
            "datasets": 1,
        }
        if report != expected:
            raise AssertionError(
                f"{SCENARIO} report mismatch: {report!r}"
            )
    print(
        "MoonLineage dedup scale: 501 input events "
        "(500 unique, 1 key-reordered duplicate), "
        "1000 shared fields; passed"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
