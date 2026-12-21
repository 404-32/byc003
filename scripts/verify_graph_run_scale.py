#!/usr/bin/env python3
"""Guard shared-job run ingestion and status against linear regressions."""

from __future__ import annotations

import argparse
import json
import subprocess
import tempfile
import time
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
SCENARIO = "shared-job-10000-runs"
NAMESPACE = "run-scale"
JOB = "shared-result"
RUN_COUNT = 10_000
ACTIVE_COUNT = 5_000
TIMEOUT_SECONDS = 8.0


def run_id(index: int) -> str:
    return str(uuid.UUID(int=0xE0000000000000000000000000000000 + index))


def event_time(index: int) -> str:
    value = datetime(2026, 12, 20, 10, 0, 0, tzinfo=timezone.utc)
    return (value + timedelta(seconds=index)).strftime("%Y-%m-%dT%H:%M:%SZ")


def event(index: int) -> dict[str, Any]:
    return {
        "eventType": "START" if index < ACTIVE_COUNT else "COMPLETE",
        "eventTime": event_time(index),
        "producer": "https://github.com/404-32/byc003",
        "schemaURL": (
            "https://openlineage.io/spec/2-0-2/"
            "OpenLineage.json#/$defs/RunEvent"
        ),
        "run": {"runId": run_id(index)},
        "job": {"namespace": NAMESPACE, "name": JOB},
        "inputs": [{"namespace": NAMESPACE, "name": "shared-input"}],
        "outputs": [{"namespace": NAMESPACE, "name": "shared-output"}],
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()

    started = time.monotonic()
    with tempfile.TemporaryDirectory(
        prefix="ml-run-scale-",
        dir=r"C:\Users\Public" if Path(r"C:\Users\Public").is_dir() else None,
    ) as temp:
        source = Path(temp) / "runs.ndjson"
        source.write_text(
            "\n".join(
                json.dumps(event(index), separators=(",", ":"))
                for index in range(RUN_COUNT)
            )
            + "\n",
            encoding="utf-8",
        )
        if source.stat().st_size > 67_108_864:
            raise AssertionError(f"{SCENARIO}: fixture exceeds the 64 MiB cap")

        remaining = TIMEOUT_SECONDS - (time.monotonic() - started)
        if remaining <= 0:
            raise AssertionError(f"{SCENARIO}: exceeded the combined time guard")
        try:
            ingested = subprocess.run(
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
                timeout=remaining,
            )
        except subprocess.TimeoutExpired as error:
            raise AssertionError(
                f"{SCENARIO}: ingestion exceeded the combined time guard"
            ) from error
        if ingested.returncode != 0:
            raise AssertionError(
                f"{SCENARIO}: ingestion failed:\n"
                f"{ingested.stdout}\n{ingested.stderr}"
            )
        expected_ingest = {
            "schema": "moonlineage.validation-report.v1",
            "valid": True,
            "input_events": RUN_COUNT,
            "run_events": RUN_COUNT,
            "jobs": 1,
            "datasets": 2,
        }
        if json.loads(ingested.stdout) != expected_ingest:
            raise AssertionError(
                f"{SCENARIO}: unexpected ingestion report: {ingested.stdout}"
            )

        remaining = TIMEOUT_SECONDS - (time.monotonic() - started)
        if remaining <= 0:
            raise AssertionError(f"{SCENARIO}: exceeded the combined time guard")
        try:
            status_result = subprocess.run(
                [
                    args.moon,
                    "run",
                    "--release",
                    "cmd/main",
                    "--",
                    "status-json",
                    str(source),
                    NAMESPACE,
                    JOB,
                ],
                cwd=ROOT,
                check=False,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=remaining,
            )
        except subprocess.TimeoutExpired as error:
            raise AssertionError(
                f"{SCENARIO}: status exceeded the combined time guard"
            ) from error
        if status_result.returncode != 0:
            raise AssertionError(
                f"{SCENARIO}: status failed:\n"
                f"{status_result.stdout}\n{status_result.stderr}"
            )
        expected_status = {
            "schema": "moonlineage.job-status.v1",
            "job": {"namespace": NAMESPACE, "name": JOB},
            "lifecycle": "succeeded",
            "active_runs": ACTIVE_COUNT,
            "current_run_id": run_id(RUN_COUNT - 1),
            "latest_event_type": "COMPLETE",
            "latest_event_time": event_time(RUN_COUNT - 1),
        }
        if json.loads(status_result.stdout) != expected_status:
            raise AssertionError(
                f"{SCENARIO}: unexpected status report: {status_result.stdout}"
            )
        elapsed = time.monotonic() - started

    print(
        f"MoonLineage run scale: {SCENARIO} passed "
        f"({RUN_COUNT} unique runs, {ACTIVE_COUNT} active) in {elapsed:.2f}s"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
