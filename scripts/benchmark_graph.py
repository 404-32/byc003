#!/usr/bin/env python3
"""Reproducible end-to-end benchmark for MoonLineage graph impact queries."""

from __future__ import annotations

import argparse
import json
import os
import platform
import statistics
import subprocess
import tempfile
import time
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NAMESPACE = "benchmark"


def write_chain(path: Path, job_count: int) -> None:
    lines = []
    for index in range(job_count):
        event = {
            "eventType": "COMPLETE",
            "eventTime": f"2026-12-11T10:00:{index % 60:02d}Z",
            "producer": "https://github.com/404-32/byc003",
            "schemaURL": (
                "https://openlineage.io/spec/2-0-2/"
                "OpenLineage.json#/$defs/RunEvent"
            ),
            "run": {"runId": str(uuid.UUID(int=0xB0000000000000000000000000000000 + index))},
            "job": {"namespace": NAMESPACE, "name": f"job-{index}"},
            "inputs": [{"namespace": NAMESPACE, "name": f"dataset-{index}"}],
            "outputs": [{"namespace": NAMESPACE, "name": f"dataset-{index + 1}"}],
        }
        lines.append(json.dumps(event, separators=(",", ":")))
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def run_once(
    moon: str,
    event_path: Path,
    job_count: int,
    downstream: bool,
    mode_args: list[str],
) -> float:
    started = time.perf_counter()
    command = "impact" if downstream else "upstream"
    target = "dataset-0" if downstream else f"dataset-{job_count}"
    result = subprocess.run(
        [
            moon,
            "run",
            *mode_args,
            "cmd/main",
            "--",
            command,
            str(event_path),
            NAMESPACE,
            target,
        ],
        cwd=ROOT,
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
        timeout=120,
    )
    elapsed = time.perf_counter() - started
    if result.returncode != 0:
        raise AssertionError(f"benchmark run failed:\n{result.stdout}\n{result.stderr}")
    expected_count = job_count
    expected = (
        f"Downstream impact: {expected_count}"
        if downstream
        else f"Upstream datasets: {expected_count}"
    )
    if expected not in result.stdout:
        raise AssertionError(f"wrong impact result: expected marker {expected!r}")
    return elapsed


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    parser.add_argument("--sizes", default="100,500,1000")
    parser.add_argument("--repeat", type=int, default=3)
    parser.add_argument(
        "--debug",
        action="store_true",
        help="measure debug execution instead of the default release profile",
    )
    parser.add_argument("--output")
    args = parser.parse_args()

    sizes = [int(value) for value in args.sizes.split(",") if value.strip()]
    if not sizes or any(value <= 0 for value in sizes):
        raise SystemExit("--sizes must contain positive integers")
    if args.repeat <= 0:
        raise SystemExit("--repeat must be positive")

    cases = []
    mode_args = ["--debug"] if args.debug else ["--release"]
    profile = "debug" if args.debug else "release"
    with tempfile.TemporaryDirectory(prefix="moonlineage-benchmark-") as temp:
        event_path = Path(temp) / "chain.ndjson"
        write_chain(event_path, 1)
        run_once(args.moon, event_path, 1, True, mode_args)
        run_once(args.moon, event_path, 1, False, mode_args)
        for job_count in sizes:
            write_chain(event_path, job_count)
            downstream_elapsed = [
                run_once(
                    args.moon,
                    event_path,
                    job_count,
                    True,
                    mode_args,
                )
                for _ in range(args.repeat)
            ]
            upstream_elapsed = [
                run_once(
                    args.moon,
                    event_path,
                    job_count,
                    False,
                    mode_args,
                )
                for _ in range(args.repeat)
            ]
            cases.append(
                {
                    "jobs": job_count,
                    "datasets": job_count + 1,
                    "downstream_datasets": job_count,
                    "upstream_datasets": job_count,
                    "repeats": args.repeat,
                    "downstream_elapsed_seconds": downstream_elapsed,
                    "downstream_median_seconds": statistics.median(
                        downstream_elapsed
                    ),
                    "upstream_elapsed_seconds": upstream_elapsed,
                    "upstream_median_seconds": statistics.median(upstream_elapsed),
                }
            )

    report = {
        "schema": "moonlineage.graph-benchmark.v1",
        "profile": profile,
        "measured_at_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "environment": {
            "platform": platform.platform(),
            "machine": platform.machine(),
            "processor": platform.processor(),
            "cpu_count": os.cpu_count(),
            "python": platform.python_version(),
        },
        "workflow": (
            f"{profile} CLI process start + NDJSON parse + incremental graph build + "
            "transitive graph query + affected-job query, measured separately "
            "for downstream and upstream"
        ),
        "shape": "linear chain with one input and one output per job",
        "cases": cases,
    }
    encoded = json.dumps(report, indent=2, ensure_ascii=False)
    print(encoded)
    if args.output:
        Path(args.output).write_text(encoded + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
