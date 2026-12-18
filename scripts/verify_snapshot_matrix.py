#!/usr/bin/env python3
"""Deterministic corruption and replay matrix for versioned snapshots."""

from __future__ import annotations

import argparse
import copy
import json
import subprocess
import tempfile
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]


def fixtures() -> list[dict[str, Any]]:
    return [
        json.loads(
            (ROOT / "compat" / name).read_text(encoding="utf-8")
        )
        for name in (
            "run-event.json",
            "dataset-event.json",
            "job-event.json",
        )
    ]


def valid_snapshot(events: list[Any]) -> dict[str, Any]:
    return {
        "schema": "moonlineage.snapshot.v1",
        "openlineageSpecVersion": "2.0.2",
        "events": events,
    }


def cases() -> list[tuple[str, str, int, str]]:
    run, dataset, job = fixtures()
    result: list[tuple[str, str, int, str]] = [
        (
            "valid-mixed-families",
            json.dumps(valid_snapshot([run, dataset, job])),
            0,
            "replayed: 3 events",
        ),
        (
            "valid-empty",
            json.dumps(valid_snapshot([])),
            0,
            "replayed: 0 events, 0 jobs, 0 datasets",
        ),
        (
            "duplicate-event-dedup",
            json.dumps(valid_snapshot([dataset, copy.deepcopy(dataset)])),
            0,
            "replayed: 1 events, 0 jobs, 1 datasets",
        ),
    ]

    bad_schema = valid_snapshot([])
    bad_schema["schema"] = "moonlineage.snapshot.v999"
    bad_spec = valid_snapshot([])
    bad_spec["openlineageSpecVersion"] = "9.9.9"
    missing_events = valid_snapshot([])
    del missing_events["events"]
    non_array = valid_snapshot([])
    non_array["events"] = {}
    invalid_second = valid_snapshot([run, {}])
    invalid_run = valid_snapshot([{"eventType": "COMPLETE"}])

    malformed = [
        ("root-array", "[]", 2, "expected JSON object"),
        ("truncated-json", '{"schema":"moonlineage.snapshot.v1"', 2, "invalid snapshot JSON"),
        (
            "duplicate-top-key",
            '{"schema":"moonlineage.snapshot.v1","schema":"moonlineage.snapshot.v1","openlineageSpecVersion":"2.0.2","events":[]}',
            2,
            "duplicate",
        ),
        (
            "wrong-snapshot-version",
            json.dumps(bad_schema),
            2,
            "unsupported MoonLineage snapshot version",
        ),
        (
            "wrong-openlineage-version",
            json.dumps(bad_spec),
            2,
            "unsupported OpenLineage version",
        ),
        (
            "missing-events",
            json.dumps(missing_events),
            2,
            "$.events",
        ),
        ("events-not-array", json.dumps(non_array), 2, "$.events: expected array"),
        (
            "invalid-second-event",
            json.dumps(invalid_second),
            2,
            "$.events[1]",
        ),
        (
            "missing-nested-required-fields",
            json.dumps(invalid_run),
            2,
            "$.events[0]",
        ),
        (
            "excessive-json-depth",
            "[" * 300 + "]" * 300,
            2,
            "JSON nesting depth exceeds the 258-level limit",
        ),
    ]
    for name, payload, code, diagnostic in malformed:
        result.append((name, payload, code, diagnostic))
    return result


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="moonlineage-snapshot-matrix-") as temp:
        root = Path(temp)
        for index, (name, payload, expected, diagnostic) in enumerate(cases()):
            path = root / f"{index:02d}-{name}.json"
            path.write_text(payload, encoding="utf-8")
            result = subprocess.run(
                [
                    args.moon,
                    "run",
                    "cmd/main",
                    "--",
                    "replay",
                    str(path),
                ],
                cwd=ROOT,
                check=False,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
            )
            if result.returncode != expected:
                raise AssertionError(
                    f"{name}: expected exit {expected}, got {result.returncode}\n"
                    f"{result.stdout}\n{result.stderr}"
                )
            if diagnostic.lower() not in (result.stdout + result.stderr).lower():
                raise AssertionError(
                    f"{name}: missing diagnostic {diagnostic!r}\n"
                    f"{result.stdout}\n{result.stderr}"
                )
    total = len(cases())
    print(f"MoonLineage snapshot matrix: {total} recovery/corruption scenarios passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
