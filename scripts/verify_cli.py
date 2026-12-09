#!/usr/bin/env python3
"""End-to-end checks for the MoonLineage command-line interface."""

from __future__ import annotations

import argparse
import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def run_cli(moon: str, args: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [moon, "run", "cmd/main", "--", *args],
        cwd=ROOT,
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
    )


def expect(condition: bool, message: str) -> None:
    if not condition:
        raise AssertionError(message)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon", help="path to the moon executable")
    args = parser.parse_args()

    demo = run_cli(args.moon, ["demo"])
    expect(demo.returncode == 0, f"demo failed:\n{demo.stdout}\n{demo.stderr}")
    expect("Graph: 3 events, 3 jobs, 4 datasets" in demo.stdout, "wrong demo counts")
    expect("ml/fraud-model-v3" in demo.stdout, "demo impact is incomplete")

    validate = run_cli(
        args.moon,
        ["validate", str(ROOT / "examples" / "orders.ndjson")],
    )
    expect(
        validate.returncode == 0,
        f"example validation failed:\n{validate.stdout}\n{validate.stderr}",
    )
    expect(
        "valid: 4 events, 4 run events, 3 jobs, 4 datasets" in validate.stdout,
        "wrong validation summary",
    )

    impact = run_cli(
        args.moon,
        [
            "impact",
            str(ROOT / "examples" / "orders.ndjson"),
            "s3",
            "raw/orders",
        ],
    )
    expect(impact.returncode == 0, f"impact failed:\n{impact.stdout}\n{impact.stderr}")
    for name in (
        "s3/curated/orders",
        "warehouse/ml/orders_features",
        "ml/fraud-model-v3",
        "orders/clean",
        "ml/build_features",
        "ml/train",
    ):
        expect(name in impact.stdout, f"impact output missing {name}")

    status = run_cli(
        args.moon,
        [
            "status",
            str(ROOT / "examples" / "orders.ndjson"),
            "orders",
            "clean",
        ],
    )
    expect(status.returncode == 0, f"status failed:\n{status.stdout}\n{status.stderr}")
    expect("Lifecycle: succeeded" in status.stdout, "wrong job lifecycle")
    expect("Active runs: 0" in status.stdout, "wrong active run count")

    help_result = run_cli(args.moon, ["help"])
    expect(help_result.returncode == 0, "help must exit successfully")
    expect("MoonLineage" in help_result.stdout, "help output is missing")

    unknown = run_cli(args.moon, ["unknown-command"])
    expect(unknown.returncode == 2, "unknown command must exit with status 2")

    with tempfile.TemporaryDirectory(prefix="moonlineage-cli-") as temp:
        temp_root = Path(temp)
        invalid = temp_root / "invalid.ndjson"
        invalid.write_text(
            json.dumps(
                {
                    "eventType": "COMPLETE",
                    "eventTime": "2026-12-08T10:00:00Z",
                    "producer": "https://example.com/producer",
                    "run": {"runId": "11111111-1111-4111-8111-111111111111"},
                    "job": {"namespace": "jobs", "name": "invalid"},
                }
            )
            + "\n",
            encoding="utf-8",
        )
        invalid_result = run_cli(args.moon, ["validate", str(invalid)])
        expect(invalid_result.returncode == 2, "invalid event must exit with status 2")
        expect(
            "schemaURL" in invalid_result.stderr,
            "invalid event error must identify schemaURL",
        )

        output = temp_root / "roundtrip.json"
        roundtrip = run_cli(
            args.moon,
            [
                "roundtrip",
                str(ROOT / "compat" / "run-event.json"),
                str(output),
            ],
        )
        expect(
            roundtrip.returncode == 0,
            f"roundtrip failed:\n{roundtrip.stdout}\n{roundtrip.stderr}",
        )
        original = json.loads(
            (ROOT / "compat" / "run-event.json").read_text(encoding="utf-8")
        )
        returned = json.loads(output.read_text(encoding="utf-8"))
        expect(original == returned, "CLI roundtrip changed JSON data")

        snapshot = temp_root / "graph.snapshot.json"
        snapshot_result = run_cli(
            args.moon,
            ["snapshot", str(ROOT / "examples" / "orders.ndjson"), str(snapshot)],
        )
        expect(
            snapshot_result.returncode == 0,
            f"snapshot failed:\n{snapshot_result.stdout}\n{snapshot_result.stderr}",
        )
        replay = run_cli(args.moon, ["replay", str(snapshot)])
        expect(replay.returncode == 0, f"replay failed:\n{replay.stdout}\n{replay.stderr}")
        expect(
            "replayed: 4 events, 3 jobs, 4 datasets" in replay.stdout,
            "wrong replay summary",
        )

        corrupt = temp_root / "corrupt.snapshot.json"
        corrupt.write_text(
            '{"schema":"moonlineage.snapshot.v999","openlineageSpecVersion":"2.0.2","events":[]}',
            encoding="utf-8",
        )
        corrupt_result = run_cli(args.moon, ["replay", str(corrupt)])
        expect(corrupt_result.returncode == 2, "corrupt snapshot must fail")
        expect("unsupported" in corrupt_result.stderr, "missing corruption diagnostic")

    print("MoonLineage CLI end-to-end checks: passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
