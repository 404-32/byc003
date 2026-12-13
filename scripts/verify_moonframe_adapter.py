#!/usr/bin/env python3
"""End-to-end verification for the MoonFrame CSV-to-Parquet adapter."""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ADAPTER = ROOT / "examples" / "moonframe-adapter"
FIXTURE = ADAPTER / "data" / "orders.csv"

sys.path.insert(0, str(ROOT / "scripts"))
from verify_openlineage import (  # noqa: E402
    build_consumer_event,
    validate_with_official_schema,
)


def run(
    command: list[str],
    cwd: Path,
    expected: int = 0,
) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(
        command,
        cwd=cwd,
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
    )
    if result.returncode != expected:
        raise AssertionError(
            f"command returned {result.returncode}, expected {expected}: "
            f"{' '.join(command)}\n{result.stdout}\n{result.stderr}"
        )
    return result


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()

    with tempfile.TemporaryDirectory(prefix="moonlineage-moonframe-") as temp:
        root = Path(temp)
        parquet = root / "orders.parquet"
        events = root / "events.ndjson"
        run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(FIXTURE),
                str(parquet),
                str(events),
            ],
            ADAPTER,
        )

        if not parquet.is_file() or parquet.read_bytes()[:4] != b"PAR1":
            raise AssertionError("adapter did not produce a Parquet file")
        event_objects = [
            json.loads(line)
            for line in events.read_text(encoding="utf-8").splitlines()
            if line.strip()
        ]
        if [event["eventType"] for event in event_objects] != ["START", "COMPLETE"]:
            raise AssertionError("adapter must emit START then COMPLETE")
        if len({event["run"]["runId"] for event in event_objects}) != 1:
            raise AssertionError("adapter events must share one run ID")
        complete = event_objects[1]
        if len(complete.get("inputs", [])) != 1 or len(complete.get("outputs", [])) != 1:
            raise AssertionError("complete event must contain input and output datasets")
        output_schema = complete["outputs"][0]["facets"]["schema"]
        fields = output_schema["fields"]
        if [field["name"] for field in fields] != [
            "order_id",
            "customer_id",
            "amount",
            "status",
        ]:
            raise AssertionError(f"unexpected output schema: {fields!r}")

        for index, event in enumerate(event_objects):
            source = root / f"event-{index}.json"
            roundtrip = root / f"event-{index}.roundtrip.json"
            source.write_text(json.dumps(event), encoding="utf-8")
            run(
                [
                    args.moon,
                    "run",
                    "cmd/main",
                    "--",
                    "roundtrip",
                    str(source),
                    str(roundtrip),
                ],
                ROOT,
            )
            roundtrip_object = json.loads(roundtrip.read_text(encoding="utf-8"))
            if event != roundtrip_object:
                raise AssertionError(f"event {index} changed in round trip")
            validate_with_official_schema(event)
            validate_with_official_schema(roundtrip_object)

        build_consumer_event(complete)

        bad_csv = root / "bad.csv"
        bad_csv.write_text(
            "order_id,amount\nA-1,10\n",
            encoding="utf-8",
        )
        bad_events = root / "bad.ndjson"
        bad = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(bad_csv),
                str(root / "bad.parquet"),
                str(bad_events),
            ],
            ADAPTER,
            expected=2,
        )
        if "customer_id" not in bad.stderr:
            raise AssertionError("missing-column failure is not actionable")
        if bad_events.exists():
            raise AssertionError("failed adapter run must not emit lineage events")

        oversized_csv = root / "oversized.csv"
        with oversized_csv.open("wb") as stream:
            stream.seek(67_108_865)
            stream.write(b"\n")
        oversized_events = root / "oversized.ndjson"
        oversized = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                str(oversized_csv),
                str(root / "oversized.parquet"),
                str(oversized_events),
            ],
            ADAPTER,
            expected=2,
        )
        if "67108864-byte limit" not in oversized.stderr:
            raise AssertionError("oversized adapter input diagnostic is missing")
        if oversized_events.exists():
            raise AssertionError("oversized input must not emit lineage events")

    print("MoonFrame adapter: CSV, Parquet, OpenLineage, and failure checks passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
