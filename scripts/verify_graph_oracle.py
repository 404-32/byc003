#!/usr/bin/env python3
"""Differential checks for MoonLineage graph traversal against an independent oracle."""

from __future__ import annotations

import argparse
import json
import random
import subprocess
import tempfile
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NAMESPACE = "oracle"


def make_jobs(mode: str, seed: int) -> list[dict[str, list[int]]]:
    rng = random.Random(seed)
    dataset_count = rng.randint(5, 8)
    jobs: list[dict[str, list[int]]] = []

    if mode == "cyclic":
        jobs.append({"inputs": [0], "outputs": [1]})
        jobs.append({"inputs": [1], "outputs": [0]})

    job_count = rng.randint(6, 10)
    while len(jobs) < job_count:
        if mode == "dag":
            target = rng.randrange(1, dataset_count)
            input_count = rng.randint(1, min(2, target))
            inputs = sorted(rng.sample(range(target), input_count))
            output_start = max(inputs) + 1
            output_count = rng.randint(1, min(2, dataset_count - output_start))
            outputs = sorted(rng.sample(range(output_start, dataset_count), output_count))
        else:
            input_count = rng.randint(1, min(2, dataset_count - 1))
            inputs = sorted(rng.sample(range(dataset_count), input_count))
            candidates = list(range(dataset_count))
            output_count = rng.randint(1, min(2, len(candidates)))
            outputs = sorted(rng.sample(candidates, output_count))
        if not any(
            existing["inputs"] == inputs and existing["outputs"] == outputs
            for existing in jobs
        ):
            jobs.append({"inputs": inputs, "outputs": outputs})

    return jobs


def write_events(path: Path, jobs: list[dict[str, list[int]]], seed: int) -> None:
    lines = []
    for index, job in enumerate(jobs):
        event = {
            "eventType": "COMPLETE",
            "eventTime": f"2026-12-11T10:{index:02d}:00Z",
            "producer": "https://github.com/404-32/byc003",
            "schemaURL": (
                "https://openlineage.io/spec/2-0-2/"
                "OpenLineage.json#/$defs/RunEvent"
            ),
            "run": {"runId": str(uuid.UUID(int=(seed << 16) + index))},
            "job": {"namespace": NAMESPACE, "name": f"job-{index}"},
            "inputs": [
                {"namespace": NAMESPACE, "name": f"dataset-{value}"}
                for value in job["inputs"]
            ],
            "outputs": [
                {"namespace": NAMESPACE, "name": f"dataset-{value}"}
                for value in job["outputs"]
            ],
        }
        lines.append(json.dumps(event, separators=(",", ":")))
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def reachable_datasets(
    jobs: list[dict[str, list[int]]],
    query: int,
    downstream: bool,
) -> list[int]:
    reached: set[int] = {query}
    ordered: list[int] = []
    frontier = [query]
    while frontier:
        next_frontier: list[int] = []
        for current in frontier:
            for job in jobs:
                if downstream and current in job["inputs"]:
                    candidates = job["outputs"]
                elif not downstream and current in job["outputs"]:
                    candidates = job["inputs"]
                else:
                    continue
                for candidate in candidates:
                    if candidate not in reached:
                        reached.add(candidate)
                        ordered.append(candidate)
                        next_frontier.append(candidate)
        frontier = next_frontier
    return ordered


def oracle_result(
    jobs: list[dict[str, list[int]]],
    query: int,
    downstream: bool,
) -> tuple[list[str], list[str]]:
    reached = reachable_datasets(jobs, query, downstream)
    affected_nodes = set(reached) | {query}
    datasets = [
        f'namespace="{NAMESPACE}" · name="dataset-{value}"'
        for value in reached
    ]
    affected_jobs = [
        f'namespace="{NAMESPACE}" · name="job-{index}"'
        for index, job in enumerate(jobs)
        if affected_nodes.intersection(
            job["inputs"] if downstream else job["outputs"]
        )
    ]
    return datasets, affected_jobs


def parse_report(
    text: str,
    dataset_header: str,
    job_header: str,
) -> tuple[list[str], list[str]]:
    datasets: list[str] = []
    jobs: list[str] = []
    section: list[str] | None = None
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if line.startswith(dataset_header):
            section = datasets
        elif line.startswith(job_header):
            section = jobs
        elif line.startswith("- ") and section is not None:
            section.append(line[2:])
    return datasets, jobs


def run_cli(moon: str, args: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [moon, "run", "cmd/main", "--", *args],
        cwd=ROOT,
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
    )


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    parser.add_argument("--graphs", type=int, default=6)
    args = parser.parse_args()

    scenarios = 0
    with tempfile.TemporaryDirectory(prefix="moonlineage-oracle-") as temp:
        event_path = Path(temp) / "events.ndjson"
        for graph_index in range(args.graphs):
            mode = "dag" if graph_index % 2 == 0 else "cyclic"
            seed = 20261211 + graph_index
            jobs = make_jobs(mode, seed)
            all_datasets = sorted(
                {value for job in jobs for value in job["inputs"] + job["outputs"]}
            )
            queries = [all_datasets[0], all_datasets[len(all_datasets) // 2], all_datasets[-1]]
            write_events(event_path, jobs, seed)

            for query in dict.fromkeys(queries):
                qualified_query = f"dataset-{query}"
                expected_downstream = oracle_result(jobs, query, downstream=True)
                expected_upstream = oracle_result(jobs, query, downstream=False)

                downstream = run_cli(
                    args.moon,
                    ["impact", str(event_path), NAMESPACE, qualified_query],
                )
                if downstream.returncode != 0:
                    raise AssertionError(
                        f"{mode} graph {seed} downstream query failed:\n"
                        f"{downstream.stdout}\n{downstream.stderr}"
                    )
                actual_downstream = parse_report(
                    downstream.stdout,
                    "Downstream impact:",
                    "Affected jobs:",
                )
                if actual_downstream != expected_downstream:
                    raise AssertionError(
                        f"{mode} graph {seed} dataset-{query} downstream mismatch\n"
                        f"expected={expected_downstream}\nactual={actual_downstream}"
                    )

                upstream = run_cli(
                    args.moon,
                    ["upstream", str(event_path), NAMESPACE, qualified_query],
                )
                if upstream.returncode != 0:
                    raise AssertionError(
                        f"{mode} graph {seed} upstream query failed:\n"
                        f"{upstream.stdout}\n{upstream.stderr}"
                    )
                actual_upstream = parse_report(
                    upstream.stdout,
                    "Upstream datasets:",
                    "Upstream jobs:",
                )
                if actual_upstream != expected_upstream:
                    raise AssertionError(
                        f"{mode} graph {seed} dataset-{query} upstream mismatch\n"
                        f"expected={expected_upstream}\nactual={actual_upstream}"
                    )
                scenarios += 2

    print(f"MoonLineage independent graph oracle: {scenarios} scenarios passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
