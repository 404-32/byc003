#!/usr/bin/env python3
"""Guard large valid column-lineage SQL against quadratic alias/source scans."""

from __future__ import annotations

import argparse
import json
import subprocess
import tempfile
import time
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
SCENARIO_NAMES = [
    "wide-projection-fanout",
    "deep-join-alias-chain",
    "wide-union-source-fanin",
]
TOTAL_SECONDS = 10.0


def fixtures() -> list[tuple[str, str, dict[str, Any]]]:
    projections = 80_000
    projection_sql = (
        "SELECT "
        + ", ".join(f"a AS c{index}" for index in range(projections))
        + " FROM t;"
    )
    join_count = 20_000
    join_sql = (
        "SELECT t0.a FROM t0 "
        + " ".join(
            f"INNER JOIN t{index} AS a{index} ON t0.a = a{index}.a"
            for index in range(1, join_count + 1)
        )
        + ";"
    )
    branches = 28_000
    union_sql = (
        " UNION ALL ".join(
            f"SELECT a FROM t{index}" for index in range(branches)
        )
        + ";"
    )
    return [
        (
            SCENARIO_NAMES[0],
            projection_sql,
            {
                "source_tables": ["t"],
                "output_count": projections,
                "first_output": {
                    "output": "c0",
                    "inputs": [{"table": "t", "column": "a"}],
                },
                "last_output": {
                    "output": f"c{projections - 1}",
                    "inputs": [{"table": "t", "column": "a"}],
                },
            },
        ),
        (
            SCENARIO_NAMES[1],
            join_sql,
            {
                "source_tables": [
                    f"t{index}" for index in range(join_count + 1)
                ],
                "output_count": 1,
                "first_output": {
                    "output": "a",
                    "inputs": [{"table": "t0", "column": "a"}],
                },
                "last_output": {
                    "output": "a",
                    "inputs": [{"table": "t0", "column": "a"}],
                },
            },
        ),
        (
            SCENARIO_NAMES[2],
            union_sql,
            {
                "source_tables": [f"t{index}" for index in range(branches)],
                "output_count": 1,
                "first_output": {
                    "output": "a",
                    "inputs": [
                        {"table": f"t{index}", "column": "a"}
                        for index in range(branches)
                    ],
                },
                "last_output": {
                    "output": "a",
                    "inputs": [
                        {"table": f"t{index}", "column": "a"}
                        for index in range(branches)
                    ],
                },
            },
        ),
    ]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()
    fixtures_list = fixtures()
    with tempfile.TemporaryDirectory(
        prefix="ml-column-scale-",
        dir=r"C:\Users\Public" if Path(r"C:\Users\Public").is_dir() else None,
    ) as temp:
        root = Path(temp)
        started = time.monotonic()
        for index, (name, sql, expected) in enumerate(fixtures_list):
            if len(sql.encode("utf-8")) > 1_048_576:
                raise AssertionError(f"{name}: fixture exceeds the 1 MiB SQL cap")
            path = root / f"{index}.sql"
            path.write_text(sql, encoding="utf-8")
            remaining = TOTAL_SECONDS - (time.monotonic() - started)
            if remaining <= 0:
                raise AssertionError(
                    f"{name}: exceeded the combined {TOTAL_SECONDS:.0f}s scale guard"
                )
            try:
                result = subprocess.run(
                    [
                        args.moon,
                        "run",
                        "--release",
                        "cmd/main",
                        "--",
                        "column-lineage",
                        str(path),
                    ],
                    cwd=ROOT,
                    check=False,
                    capture_output=True,
                    timeout=remaining,
                )
            except subprocess.TimeoutExpired as error:
                raise AssertionError(
                    f"{name}: exceeded the combined {TOTAL_SECONDS:.0f}s scale guard"
                ) from error
            if result.returncode != 0:
                raise AssertionError(
                    f"{name}: CLI failed ({result.returncode}): "
                    f"{result.stderr.decode('utf-8', 'replace')}"
                )
            report = json.loads(result.stdout.decode("utf-8"))
            outputs = report["outputs"]
            if (
                report["source_tables"] != expected["source_tables"]
                or len(outputs) != expected["output_count"]
                or outputs[0] != expected["first_output"]
                or outputs[-1] != expected["last_output"]
            ):
                raise AssertionError(
                    f"{name}: report shape or boundary mappings changed"
                )
        elapsed = time.monotonic() - started
    print(
        "MoonLineage column scale: "
        f"{len(SCENARIO_NAMES)} large valid SQL scenarios passed in "
        f"{elapsed:.2f}s"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
