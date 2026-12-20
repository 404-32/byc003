#!/usr/bin/env python3
"""Generated supported-SQL differential checks for column lineage."""

from __future__ import annotations

import argparse
import json
import random
import subprocess
import tempfile
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]


def make_branch(
    rng: random.Random,
    output_names: list[str] | None,
    alias_prefix: str,
) -> tuple[str, dict[str, Any]]:
    source_count = rng.randint(1, 5)
    sources = []
    for index in range(source_count):
        table = f"source_{rng.randint(0, 4)}"
        alias = f"{alias_prefix}{index}"
        sources.append((table, alias))

    if output_names is None:
        output_names = [f"out_{index}" for index in range(rng.randint(1, 4))]
    projections = []
    mappings = []
    for output in output_names:
        table, alias = rng.choice(sources)
        column = f"col_{rng.randint(0, 5)}"
        projections.append(f"{alias}.{column} AS {output}")
        mappings.append(
            {
                "output": output,
                "inputs": [{"table": table, "column": column}],
            }
        )

    sql = "SELECT " + ", ".join(projections) + f" FROM {sources[0][0]} AS {sources[0][1]}"
    for table, alias in sources[1:]:
        previous_alias = sources[0][1]
        conditions = [
            f"{previous_alias}.col_{rng.randint(0, 5)} = "
            f"{alias}.col_{rng.randint(0, 5)}"
        ]
        if rng.random() < 0.5:
            conditions.append(
                f"{previous_alias}.col_{rng.randint(0, 5)} = "
                f"{alias}.col_{rng.randint(0, 5)}"
            )
        sql += (
            f" INNER JOIN {table} AS {alias} ON "
            + " AND ".join(conditions)
        )
    return sql, {"sources": sources, "mappings": mappings}


def scenarios(count: int = 20) -> list[dict[str, Any]]:
    rng = random.Random(20261216)
    result = []
    for index in range(count):
        first_sql, first = make_branch(rng, None, "a")
        output_names = [mapping["output"] for mapping in first["mappings"]]
        sql = first_sql
        branches = [first]
        branch_count = rng.randint(1, 4)
        for branch_index in range(1, branch_count):
            next_sql, next_branch = make_branch(
                rng, output_names, chr(ord("a") + branch_index)
            )
            sql += " UNION ALL " + next_sql
            branches.append(next_branch)

        source_tables: list[str] = []
        for branch in branches:
            for table, _ in branch["sources"]:
                if table not in source_tables:
                    source_tables.append(table)
        outputs = [
            {
                "output": mapping["output"],
                "inputs": [dict(source) for source in mapping["inputs"]],
            }
            for mapping in first["mappings"]
        ]
        for branch in branches[1:]:
            for output_index, mapping in enumerate(branch["mappings"]):
                existing = outputs[output_index]["inputs"]
                for source in mapping["inputs"]:
                    if source not in existing:
                        existing.append(dict(source))
        result.append(
            {
                "name": f"generated-{index:02d}",
                "sql": sql + ";",
                "expected": {
                    "source_tables": source_tables,
                    "outputs": outputs,
                },
            }
        )
    return result


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="moonlineage-column-oracle-") as temp:
        root = Path(temp)
        for index, scenario in enumerate(scenarios()):
            path = root / f"{index:02d}.sql"
            path.write_text(scenario["sql"], encoding="utf-8")
            result = subprocess.run(
                [
                    args.moon,
                    "run",
                    "cmd/main",
                    "--",
                    "column-lineage",
                    str(path),
                ],
                cwd=ROOT,
                check=False,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
            )
            if result.returncode != 0:
                raise AssertionError(
                    f"{scenario['name']} failed:\n"
                    f"{scenario['sql']}\n{result.stdout}\n{result.stderr}"
                )
            report = json.loads(result.stdout)
            actual = {
                "source_tables": report["source_tables"],
                "outputs": report["outputs"],
            }
            if actual != scenario["expected"]:
                raise AssertionError(
                    f"{scenario['name']} mismatch\n"
                    f"sql={scenario['sql']}\n"
                    f"expected={scenario['expected']}\nactual={actual}"
                )
    print(
        f"MoonLineage independent column oracle: {len(scenarios())} scenarios passed"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
