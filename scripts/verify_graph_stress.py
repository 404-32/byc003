#!/usr/bin/env python3
"""Deterministic medium-scale graph correctness checks for CI."""

from __future__ import annotations

import argparse
import json
import subprocess
import tempfile
import time
import uuid
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
NAMESPACE = "stress"
SCENARIO_NAMES = (
    "layered-downstream",
    "layered-upstream",
    "ring-downstream",
    "ring-upstream",
    "max-linear-10000",
)


def event(
    index: int,
    job: str,
    inputs: list[str],
    outputs: list[str],
) -> dict[str, Any]:
    return {
        "eventType": "COMPLETE",
        "eventTime": f"2026-12-16T10:{index // 60 % 60:02d}:{index % 60:02d}Z",
        "producer": "https://github.com/404-32/byc003",
        "schemaURL": (
            "https://openlineage.io/spec/2-0-2/"
            "OpenLineage.json#/$defs/RunEvent"
        ),
        "run": {
            "runId": str(
                uuid.UUID(int=0xD0000000000000000000000000000000 + index)
            )
        },
        "job": {"namespace": NAMESPACE, "name": job},
        "inputs": [{"namespace": NAMESPACE, "name": value} for value in inputs],
        "outputs": [
            {"namespace": NAMESPACE, "name": value} for value in outputs
        ],
    }


def write_events(path: Path, events: list[dict[str, Any]]) -> None:
    path.write_text(
        "\n".join(json.dumps(item, separators=(",", ":")) for item in events)
        + "\n",
        encoding="utf-8",
    )


def oracle(
    relations: list[tuple[str, list[str], list[str]]],
    query: str,
    downstream: bool,
) -> tuple[list[str], list[str]]:
    datasets = [query]
    index = 0
    while index < len(datasets):
        current = datasets[index]
        for _, inputs, outputs in relations:
            edges = inputs if downstream else outputs
            candidates = outputs if downstream else inputs
            if current in edges:
                for candidate in candidates:
                    if candidate not in datasets:
                        datasets.append(candidate)
        index += 1
    reached = set(datasets)
    jobs = [
        job
        for job, inputs, outputs in relations
        if reached.intersection(inputs if downstream else outputs)
    ]
    qualified_datasets = [
        f'namespace="{NAMESPACE}" · name="{value}"'
        for value in datasets
        if value != query
    ]
    qualified_jobs = [
        f'namespace="{NAMESPACE}" · name="{job}"' for job in jobs
    ]
    return qualified_datasets, qualified_jobs


def run_cli(
    moon: str,
    command: str,
    path: Path,
    query: str,
) -> tuple[set[str], set[str], float]:
    started = time.perf_counter()
    result = subprocess.run(
        [
            moon,
            "run",
            "--release",
            "cmd/main",
            "--",
            command,
            str(path),
            NAMESPACE,
            query,
        ],
        cwd=ROOT,
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    elapsed = time.perf_counter() - started
    if result.returncode != 0:
        raise AssertionError(
            f"{command} failed:\n{result.stdout}\n{result.stderr}"
        )
    datasets: set[str] = set()
    jobs: set[str] = set()
    section: set[str] | None = None
    for raw in result.stdout.splitlines():
        line = raw.strip()
        if line.startswith("Downstream impact:") or line.startswith(
            "Upstream datasets:"
        ):
            section = datasets
        elif line.startswith("Affected jobs:") or line.startswith(
            "Upstream jobs:"
        ):
            section = jobs
        elif line.startswith("- ") and section is not None:
            section.add(line[2:])
    return datasets, jobs, elapsed


def compare(
    name: str,
    moon: str,
    path: Path,
    relations: list[tuple[str, list[str], list[str]]],
    query: str,
    downstream: bool,
) -> float:
    command = "impact" if downstream else "upstream"
    expected = oracle(relations, query, downstream)
    actual_datasets, actual_jobs, elapsed = run_cli(
        moon, command, path, query
    )
    if actual_datasets != set(expected[0]) or actual_jobs != set(expected[1]):
        raise AssertionError(
            f"{name} mismatch\n"
            f"expected datasets={len(expected[0])} jobs={len(expected[1])}\n"
            f"actual datasets={len(actual_datasets)} jobs={len(actual_jobs)}"
        )
    return elapsed


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()

    layers = 25
    width = 32
    layered_relations: list[tuple[str, list[str], list[str]]] = []
    layered_events: list[dict[str, Any]] = []
    event_index = 0
    for layer in range(1, layers + 1):
        for column in range(width):
            job = f"layer-{layer:02d}-job-{column:02d}"
            inputs = [
                f"layer-{layer - 1:02d}-data-{column:02d}",
                f"layer-{layer - 1:02d}-data-{(column + 1) % width:02d}",
            ]
            outputs = [f"layer-{layer:02d}-data-{column:02d}"]
            layered_relations.append((job, inputs, outputs))
            layered_events.append(event(event_index, job, inputs, outputs))
            event_index += 1

    ring_size = 120
    ring_relations: list[tuple[str, list[str], list[str]]] = []
    ring_events: list[dict[str, Any]] = []
    for index in range(ring_size):
        job = f"ring-job-{index:03d}"
        inputs = [f"ring-data-{index:03d}"]
        outputs = [f"ring-data-{(index + 1) % ring_size:03d}"]
        ring_relations.append((job, inputs, outputs))
        ring_events.append(event(event_index, job, inputs, outputs))
        event_index += 1

    max_linear_size = 10_000
    max_relations: list[tuple[str, list[str], list[str]]] = []
    max_events: list[dict[str, Any]] = []
    for index in range(max_linear_size):
        job = f"linear-job-{index:05d}"
        inputs = [f"linear-data-{index:05d}"]
        outputs = [f"linear-data-{index + 1:05d}"]
        max_relations.append((job, inputs, outputs))
        max_events.append(event(event_index, job, inputs, outputs))
        event_index += 1

    with tempfile.TemporaryDirectory(prefix="moonlineage-stress-") as temp:
        root = Path(temp)
        layered_path = root / "layered.ndjson"
        ring_path = root / "ring.ndjson"
        max_path = root / "linear-10000.ndjson"
        write_events(layered_path, layered_events)
        write_events(ring_path, ring_events)
        write_events(max_path, max_events)

        timings = {
            SCENARIO_NAMES[0]: compare(
                SCENARIO_NAMES[0],
                args.moon,
                layered_path,
                layered_relations,
                "layer-00-data-00",
                True,
            ),
            SCENARIO_NAMES[1]: compare(
                SCENARIO_NAMES[1],
                args.moon,
                layered_path,
                layered_relations,
                f"layer-{layers:02d}-data-00",
                False,
            ),
            SCENARIO_NAMES[2]: compare(
                SCENARIO_NAMES[2],
                args.moon,
                ring_path,
                ring_relations,
                "ring-data-000",
                True,
            ),
            SCENARIO_NAMES[3]: compare(
                SCENARIO_NAMES[3],
                args.moon,
                ring_path,
                ring_relations,
                "ring-data-000",
                False,
            ),
            SCENARIO_NAMES[4]: compare(
                SCENARIO_NAMES[4],
                args.moon,
                max_path,
                max_relations,
                "linear-data-00000",
                True,
            ),
        }
    print(
        "MoonLineage graph stress: 5 scenarios passed "
        f"(800 layered jobs, {ring_size}-node ring, {max_linear_size}-job linear; "
        f"measured seconds: {', '.join(f'{key}={value:.3f}' for key, value in timings.items())})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
