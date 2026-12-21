#!/usr/bin/env python3
"""Guard high-fan-in job ingestion against quadratic dataset deduplication."""

from __future__ import annotations

import argparse
import json
import subprocess
import tempfile
import time
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
SCENARIO_NAMES = [
    "two-event-job-dataset-fanin",
    "duplicate-dataset-lists",
    "shared-dataset-10000-jobs",
]
TOTAL_SECONDS = 8.0


def make_event(
    state: str,
    event_time: str,
    inputs: list[dict[str, str]],
    outputs: list[dict[str, str]],
    job_name: str = "fanin",
    run_id: str = "11111111-1111-4111-8111-111111111111",
) -> dict[str, Any]:
    return {
        "eventType": state,
        "eventTime": event_time,
        "producer": "https://example.com/producer",
        "schemaURL": (
            "https://openlineage.io/spec/2-0-2/"
            "OpenLineage.json#/$defs/RunEvent"
        ),
        "run": {"runId": run_id},
        "job": {"namespace": "scale", "name": job_name},
        "inputs": inputs,
        "outputs": outputs,
    }


def fixture_lines() -> list[tuple[str, list[str], dict[str, int]]]:
    per_side = 13_000
    first_inputs = [
        {"namespace": "scale", "name": f"i0_{index}"}
        for index in range(per_side)
    ]
    first_outputs = [
        {"namespace": "scale", "name": f"o0_{index}"}
        for index in range(per_side)
    ]
    second_inputs = [
        {"namespace": "scale", "name": f"i1_{index}"}
        for index in range(per_side)
    ]
    second_outputs = [
        {"namespace": "scale", "name": f"o1_{index}"}
        for index in range(per_side)
    ]
    lines = [
        json.dumps(
            make_event(
                "START",
                "2026-12-20T10:00:00Z",
                first_inputs,
                first_outputs,
            ),
            separators=(",", ":"),
        ),
        json.dumps(
            make_event(
                "COMPLETE",
                "2026-12-20T10:01:00Z",
                second_inputs,
                second_outputs,
            ),
            separators=(",", ":"),
        ),
    ]

    dup_inputs = [
        {"namespace": "scale", "name": f"di{index}"}
        for index in range(5_000)
    ] * 2
    dup_outputs = [
        {"namespace": "scale", "name": f"do{index}"}
        for index in range(5_000)
    ] * 2
    dup_lines = [
        json.dumps(
            make_event(
                "START",
                "2026-12-20T10:00:00Z",
                dup_inputs,
                dup_outputs,
            ),
            separators=(",", ":"),
        ),
        json.dumps(
            make_event(
                "COMPLETE",
                "2026-12-20T10:01:00Z",
                dup_inputs,
                dup_outputs,
            ),
            separators=(",", ":"),
        ),
    ]
    shared_job_lines = [
        json.dumps(
            make_event(
                "COMPLETE",
                "2026-12-20T10:00:00Z",
                [{"namespace": "scale", "name": "shared-input"}],
                [{"namespace": "scale", "name": f"shared-output-{index}"}],
                job_name=f"shared-job-{index}",
                run_id=f"{index + 1:08x}-1111-4111-8111-111111111111",
            ),
            separators=(",", ":"),
        )
        for index in range(10_000)
    ]
    return [
        (
            SCENARIO_NAMES[0],
            lines,
            {"input_events": 2, "run_events": 2, "jobs": 1, "datasets": 52_000},
        ),
        (
            SCENARIO_NAMES[1],
            dup_lines,
            {"input_events": 2, "run_events": 2, "jobs": 1, "datasets": 10_000},
        ),
        (
            SCENARIO_NAMES[2],
            shared_job_lines,
            {
                "input_events": 10_000,
                "run_events": 10_000,
                "jobs": 10_000,
                "datasets": 10_001,
            },
        ),
    ]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()
    fixtures = fixture_lines()
    with tempfile.TemporaryDirectory(
        prefix="ml-graph-ingest-",
        dir=r"C:\Users\Public" if Path(r"C:\Users\Public").is_dir() else None,
    ) as temp:
        root = Path(temp)
        started = time.monotonic()
        for index, (name, lines, expected) in enumerate(fixtures):
            if any(len(line.encode("utf-8")) > 1_048_576 for line in lines):
                raise AssertionError(f"{name}: fixture exceeds the 1 MiB line cap")
            path = root / f"{index}.ndjson"
            path.write_text("\n".join(lines) + "\n", encoding="utf-8")
            remaining = TOTAL_SECONDS - (time.monotonic() - started)
            if remaining <= 0:
                raise AssertionError(
                    f"{name}: exceeded the combined {TOTAL_SECONDS:.0f}s scale guard"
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
                        str(path),
                    ],
                    cwd=ROOT,
                    check=False,
                    capture_output=True,
                    timeout=remaining,
                )
            except subprocess.TimeoutExpired as error:
                raise AssertionError(
                    f"{name}: exceeded the combined {TOTAL_SECONDS:.0f}s scale guard"
                ) from error
            if result.returncode != 0:
                raise AssertionError(
                    f"{name}: CLI failed ({result.returncode}): "
                    f"{result.stderr.decode('utf-8', 'replace')}"
                )
            report = json.loads(result.stdout.decode("utf-8"))
            actual = {
                "input_events": report.get("input_events"),
                "run_events": report.get("run_events"),
                "jobs": report.get("jobs"),
                "datasets": report.get("datasets"),
            }
            if actual != expected:
                raise AssertionError(
                    f"{name}: report mismatch, expected {expected}, got {actual}"
                )
        elapsed = time.monotonic() - started
    print(
        "MoonLineage graph ingest scale: "
        f"{len(SCENARIO_NAMES)} high-fanin scenarios passed in {elapsed:.2f}s"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
