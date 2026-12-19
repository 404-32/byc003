#!/usr/bin/env python3
"""Verify merged snapshot output stays within the replayable byte budget."""

from __future__ import annotations

import argparse
import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCENARIO = "merged-output-byte-limit"
EVENT_INPUT_LIMIT = 67_108_864
SNAPSHOT_LIMIT = 67_174_400
HALF_EVENTS = 5_000
PADDING_BYTES = 6_600


def write_half(
    path: Path,
    run_base: int,
) -> None:
    padding = "a" * PADDING_BYTES
    with path.open("w", encoding="utf-8") as stream:
        for index in range(HALF_EVENTS):
            event = {
                "eventType": "COMPLETE",
                "eventTime": "2026-12-18T10:00:00Z",
                "producer": "https://example.com/producer",
                "schemaURL": (
                    "https://openlineage.io/spec/2-0-2/"
                    "OpenLineage.json#/$defs/RunEvent"
                ),
                "run": {
                    "runId": (
                        f"{run_base + index:08x}-"
                        "1111-4111-8111-111111111111"
                    )
                },
                "job": {"namespace": "budget", "name": "job"},
                "x-padding": padding,
            }
            stream.write(
                json.dumps(event, separators=(",", ":")) + "\n"
            )


def run(
    moon: str,
    arguments: list[str],
    timeout: int,
) -> subprocess.CompletedProcess[str]:
    try:
        return subprocess.run(
            [moon, "run", "--release", "cmd/main", "--", *arguments],
            cwd=ROOT,
            check=False,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout,
        )
    except subprocess.TimeoutExpired as error:
        raise AssertionError(
            f"{SCENARIO}: exceeded {timeout}s budget guard"
        ) from error


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()

    with tempfile.TemporaryDirectory(
        prefix="ml-snapshot-budget-",
        dir=r"C:\Users\Public" if Path(r"C:\Users\Public").is_dir() else None,
    ) as temp:
        root = Path(temp)
        first = root / "first.ndjson"
        second = root / "second.ndjson"
        base_snapshot = root / "base.snapshot.json"
        merged_snapshot = root / "merged.snapshot.json"
        write_half(first, 1)
        write_half(second, 0x80000000)
        for path in (first, second):
            if not (30_000_000 < path.stat().st_size < EVENT_INPUT_LIMIT):
                raise AssertionError(
                    f"unexpected budget input size {path.stat().st_size}"
                )

        initial = run(
            args.moon,
            ["snapshot", str(first), str(base_snapshot)],
            60,
        )
        if initial.returncode != 0:
            raise AssertionError(
                f"base snapshot failed:\n"
                f"{initial.stdout}\n{initial.stderr}"
            )
        if not (
            30_000_000 < base_snapshot.stat().st_size < SNAPSHOT_LIMIT
        ):
            raise AssertionError(
                f"base snapshot size is unexpected: "
                f"{base_snapshot.stat().st_size}"
            )
        base_before = base_snapshot.read_bytes()

        merged = run(
            args.moon,
            [
                "snapshot-update",
                str(base_snapshot),
                str(second),
                str(merged_snapshot),
            ],
            90,
        )
        if merged.returncode != 2 or merged.stdout != "":
            raise AssertionError(
                "oversized merged snapshot must fail cleanly:\n"
                f"{merged.stdout}\n{merged.stderr}"
            )
        if (
            "snapshot exceeds the 67174400-byte limit"
            not in merged.stderr
        ):
            raise AssertionError(
                f"missing merged snapshot budget diagnostic: {merged.stderr}"
            )
        if merged_snapshot.exists():
            raise AssertionError(
                "oversized merged snapshot created a destination file"
            )
        if base_snapshot.read_bytes() != base_before:
            raise AssertionError(
                "failed snapshot update modified the input snapshot"
            )

    print(
        "MoonLineage snapshot budget: two 5,000-event inputs under 64 MiB "
        "were merged; oversized combined output rejected cleanly"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
