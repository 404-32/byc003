#!/usr/bin/env python3
"""Independent oracle for split snapshot, merge, query, and status workflows."""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import verify_graph_oracle as graph_oracle  # noqa: E402

GRAPH_COUNT = 6
SEED_BASE = 20261219


def graph_cases() -> list[dict[str, Any]]:
    cases = []
    for index in range(GRAPH_COUNT):
        mode = "dag" if index % 2 == 0 else "cyclic"
        seed = SEED_BASE + index
        jobs = graph_oracle.make_jobs(mode, seed)
        datasets = sorted(
            {
                value
                for job in jobs
                for value in job["inputs"] + job["outputs"]
            }
        )
        queries = list(
            dict.fromkeys(
                [
                    datasets[0],
                    datasets[len(datasets) // 2],
                    datasets[-1],
                ]
            )
        )
        cases.append(
            {
                "mode": mode,
                "seed": seed,
                "jobs": jobs,
                "queries": queries,
            }
        )
    return cases


def scenario_ids() -> list[str]:
    result = []
    for case in graph_cases():
        prefix = f"{case['mode']}/{case['seed']}"
        result.append(f"{prefix}/split-merge")
        for query in case["queries"]:
            result.append(f"{prefix}/dataset-{query}/downstream")
            result.append(f"{prefix}/dataset-{query}/upstream")
        result.append(f"{prefix}/status")
    return result


def run_cli(
    moon: str,
    arguments: list[str],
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
            timeout=20,
        )
    except subprocess.TimeoutExpired as error:
        raise AssertionError(
            f"snapshot workflow command timed out: {arguments}"
        ) from error


def checked(
    moon: str,
    arguments: list[str],
) -> subprocess.CompletedProcess[str]:
    result = run_cli(moon, arguments)
    if result.returncode != 0:
        raise AssertionError(
            f"snapshot workflow command failed: {arguments}\n"
            f"{result.stdout}\n{result.stderr}"
        )
    return result


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()

    scenarios = 0
    with tempfile.TemporaryDirectory(
        prefix="ml-snapshot-workflow-",
        dir=r"C:\Users\Public" if Path(r"C:\Users\Public").is_dir() else None,
    ) as temp:
        root = Path(temp)
        for case_index, case in enumerate(graph_cases()):
            full_path = root / f"{case_index}.ndjson"
            graph_oracle.write_events(
                full_path,
                case["jobs"],
                case["seed"],
            )
            lines = full_path.read_text(encoding="utf-8").splitlines()
            cut = len(lines) // 2
            first_path = root / f"{case_index}.first.ndjson"
            second_path = root / f"{case_index}.second.ndjson"
            first_path.write_text(
                "\n".join(lines[:cut]) + "\n",
                encoding="utf-8",
            )
            second_path.write_text(
                "\n".join(lines[cut:]) + "\n",
                encoding="utf-8",
            )
            base_snapshot = root / f"{case_index}.base.snapshot.json"
            merged_snapshot = root / f"{case_index}.merged.snapshot.json"
            checked(
                args.moon,
                ["snapshot", str(first_path), str(base_snapshot)],
            )
            checked(
                args.moon,
                [
                    "snapshot-update",
                    str(base_snapshot),
                    str(second_path),
                    str(merged_snapshot),
                ],
            )
            expected_events = [
                json.loads(line)
                for line in lines
                if line.strip()
            ]
            actual_events = json.loads(
                merged_snapshot.read_text(encoding="utf-8")
            )["events"]
            if actual_events != expected_events:
                raise AssertionError(
                    f"{case['mode']} graph {case['seed']} merge changed events"
                )
            scenarios += 1

            for query in case["queries"]:
                qualified = f"dataset-{query}"
                for direction, command, headers, downstream in (
                    (
                        "downstream",
                        "impact",
                        ("Downstream impact:", "Affected jobs:"),
                        True,
                    ),
                    (
                        "upstream",
                        "upstream",
                        ("Upstream datasets:", "Upstream jobs:"),
                        False,
                    ),
                ):
                    expected = graph_oracle.oracle_result(
                        case["jobs"],
                        query,
                        downstream,
                    )
                    result = checked(
                        args.moon,
                        [
                            "--snapshot",
                            str(merged_snapshot),
                            command,
                            graph_oracle.NAMESPACE,
                            qualified,
                        ],
                    )
                    actual = graph_oracle.parse_report(
                        result.stdout,
                        *headers,
                    )
                    if actual != expected:
                        raise AssertionError(
                            f"{case['mode']} graph {case['seed']} "
                            f"{qualified} {direction} mismatch\n"
                            f"expected={expected}\nactual={actual}"
                        )
                    scenarios += 1

            status = json.loads(
                checked(
                    args.moon,
                    [
                        "--snapshot",
                        str(merged_snapshot),
                        "status-json",
                        graph_oracle.NAMESPACE,
                        "job-0",
                    ],
                ).stdout
            )
            if (
                status["lifecycle"] != "succeeded"
                or status["active_runs"] != 0
            ):
                raise AssertionError(
                    f"{case['mode']} graph {case['seed']} status mismatch: "
                    f"{status!r}"
                )
            scenarios += 1

    if scenarios != len(scenario_ids()):
        raise AssertionError(
            f"scenario count mismatch: {scenarios} != {len(scenario_ids())}"
        )
    print(
        f"MoonLineage snapshot workflow oracle: {scenarios} scenarios "
        f"across {GRAPH_COUNT} graphs passed"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
