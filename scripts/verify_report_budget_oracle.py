#!/usr/bin/env python3
"""Independently check the bounded HTML report preflight against real bytes."""

from __future__ import annotations

import argparse
import json
import random
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCENARIO = "report-budget/mixed-graph-upper-bound"
LIMIT = 8_388_608
NAMESPACE = "budget-oracle"
SEED = 20261224
POSITIVE_CASES = 30
NEGATIVE_CASES = 6
ALPHABET = ["a", "&", "<", ">", '"', "'", "\x01", "\u202e", "🚀", "数据", "\u061c"]


def random_text(rng: random.Random, length: int) -> str:
    return "".join(rng.choice(ALPHABET) for _ in range(length))


def utf16_units(text: str) -> int:
    return len(text.encode("utf-16-le")) // 2


def label_bound(text: str, occurrences: int) -> int:
    return utf16_units(text) * 8 * occurrences


def report_label(name: str) -> str:
    return f'namespace="{NAMESPACE}" · name="{name}"'


def dataset_ref(name: str) -> dict[str, str]:
    return {"namespace": NAMESPACE, "name": name}


def run_event(
    run_id: str,
    minute: int,
    job: str,
    inputs: list[dict[str, str]],
    outputs: list[dict[str, str]],
) -> dict[str, object]:
    return {
        "eventType": "COMPLETE",
        "eventTime": f"2026-12-24T22:{minute:02d}:00Z",
        "producer": "https://example.com/producer",
        "schemaURL": (
            "https://openlineage.io/spec/2-0-2/"
            "OpenLineage.json#/$defs/RunEvent"
        ),
        "run": {"runId": run_id},
        "job": {"namespace": NAMESPACE, "name": job},
        "inputs": inputs,
        "outputs": outputs,
    }


def run_cli(
    moon: str,
    arguments: list[str],
    cwd: Path,
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [moon, "run", "cmd/main", "--", *arguments],
        cwd=cwd,
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=60,
    )


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()
    rng = random.Random(SEED)

    with tempfile.TemporaryDirectory(prefix="moonlineage-report-budget-") as temp:
        root = Path(temp)
        for case_index in range(POSITIVE_CASES):
            source_name = "case.ndjson"
            target = random_text(rng, rng.randint(1, 5_000))
            upstream = [
                f"u{index}-" + random_text(rng, rng.choice([0, 50, 500, 3_000, 12_000]))
                for index in range(3)
            ]
            downstream = [
                f"d{index}-" + random_text(rng, rng.choice([0, 50, 500, 3_000, 5_000]))
                for index in range(2)
            ]
            events = [
                run_event(
                    "00000001-0000-4000-8000-000000000001",
                    0,
                    "merge",
                    [dataset_ref(name) for name in upstream],
                    [dataset_ref("hop")],
                ),
                run_event(
                    "00000002-0000-4000-8000-000000000002",
                    1,
                    "transform",
                    [dataset_ref("hop")],
                    [dataset_ref("mid")],
                ),
                run_event(
                    "00000003-0000-4000-8000-000000000003",
                    2,
                    "publish",
                    [dataset_ref("mid")],
                    [dataset_ref(target)],
                ),
                run_event(
                    "00000004-0000-4000-8000-000000000004",
                    3,
                    "consume",
                    [dataset_ref(target)],
                    [dataset_ref(name) for name in downstream],
                ),
            ]
            lines = [
                json.dumps(event, separators=(",", ":")) + "\n"
                for event in events
            ]
            if not all(len(line.encode("utf-8")) <= 1_048_576 for line in lines):
                raise AssertionError(f"positive case {case_index} exceeds line limit")
            source = root / source_name
            source.write_text("".join(lines), encoding="utf-8")
            output = root / f"positive-{case_index}.html"
            predicted_upper = 65_536
            predicted_upper += label_bound(source_name, 1)
            predicted_upper += label_bound(report_label(target), 3)
            predicted_upper += sum(
                label_bound(report_label(name), 2)
                for name in ["hop", "mid", *upstream]
            )
            predicted_upper += sum(
                label_bound(report_label(name), 1)
                for name in downstream
            )
            predicted_upper += sum(
                label_bound(report_label(name), 1)
                for name in ["merge", "transform", "publish", "consume"]
            )
            if predicted_upper > LIMIT:
                raise AssertionError(
                    f"positive case {case_index} exceeded oracle budget: "
                    f"{predicted_upper}"
                )
            result = run_cli(
                args.moon,
                ["report", str(source), str(output), NAMESPACE, target],
                ROOT,
            )
            if result.returncode != 0:
                raise AssertionError(
                    f"positive case {case_index} failed:\n"
                    f"{result.stdout}\n{result.stderr}"
                )
            actual = output.stat().st_size
            if actual > predicted_upper:
                raise AssertionError(
                    f"positive case {case_index} wrote {actual} bytes above "
                    f"the independent upper bound {predicted_upper}"
                )

        for case_index in range(NEGATIVE_CASES):
            width = 270_000 + case_index * 2_000
            long_inputs = [
                dataset_ref(f"source-{index}-" + ("&" * width))
                for index in range(3)
            ]
            events = [
                run_event(
                    "10000001-0000-4000-8000-000000000001",
                    0,
                    "merge",
                    long_inputs,
                    [dataset_ref("hop")],
                ),
                run_event(
                    "10000002-0000-4000-8000-000000000002",
                    1,
                    "publish",
                    [dataset_ref("hop")],
                    [dataset_ref("target")],
                ),
            ]
            lines = [
                json.dumps(event, separators=(",", ":")) + "\n"
                for event in events
            ]
            if not all(len(line.encode("utf-8")) <= 1_048_576 for line in lines):
                raise AssertionError(f"negative case {case_index} exceeds line limit")
            source = root / "negative.ndjson"
            source.write_text("".join(lines), encoding="utf-8")
            output = root / f"negative-{case_index}.html"
            preserved = f"preserve-me-{case_index}"
            output.write_text(preserved, encoding="utf-8")
            result = run_cli(
                args.moon,
                ["report", str(source), str(output), NAMESPACE, "target"],
                ROOT,
            )
            if (
                result.returncode != 2
                or result.stdout != ""
                or "estimated upper bound:" not in result.stderr
                or output.read_text(encoding="utf-8") != preserved
            ):
                raise AssertionError(
                    f"negative case {case_index} did not preserve output via "
                    f"preflight:\n{result.stdout}\n{result.stderr}"
                )

    print(
        "MoonLineage report budget oracle: "
        f"{POSITIVE_CASES} positive mixed graphs and "
        f"{NEGATIVE_CASES} preflight rejections passed"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
