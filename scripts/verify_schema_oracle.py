#!/usr/bin/env python3
"""Independent oracle for recursive schema compatibility policy."""

from __future__ import annotations

import argparse
import copy
import json
import random
import subprocess
import tempfile
from collections import Counter
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
SCALAR_TYPES = ["LONG", "STRING", "DECIMAL", "BOOLEAN"]


def make_field(
    rng: random.Random,
    name: str,
    depth: int,
    nested: bool,
) -> dict[str, Any]:
    field: dict[str, Any] = {"name": name}
    if nested and depth < 2 and rng.random() < 0.55:
        field["type"] = "STRUCT"
        field["fields"] = [
            make_field(rng, f"{name}_child_{index}", depth + 1, True)
            for index in range(rng.randint(1, 3))
        ]
    else:
        field["type"] = rng.choice(SCALAR_TYPES)
    nullability = rng.random()
    if nullability < 0.45:
        field["nullable"] = False
    elif nullability < 0.85:
        field["nullable"] = True
    return field


def make_schema(rng: random.Random) -> list[dict[str, Any]]:
    count = rng.randint(2, 5)
    return [
        make_field(rng, f"field_{index}", 0, True)
        for index in range(count)
    ]


def field_lists(
    fields: list[dict[str, Any]],
) -> list[list[dict[str, Any]]]:
    result = [fields]
    for field in fields:
        if "fields" in field:
            result.extend(field_lists(field["fields"]))
    return result


def unique_name(fields: list[dict[str, Any]], base: str) -> str:
    existing = {field["name"] for field in fields}
    index = 0
    while f"{base}_{index}" in existing:
        index += 1
    return f"{base}_{index}"


def mutate_schema(
    rng: random.Random,
    before: list[dict[str, Any]],
    mutation_count: int,
) -> list[dict[str, Any]]:
    after = copy.deepcopy(before)
    for mutation_index in range(mutation_count):
        lists = field_lists(after)
        target = rng.choice(lists)
        operation = rng.randrange(6)
        if operation == 0 and target:
            target.pop(rng.randrange(len(target)))
        elif operation == 1 and target:
            field = rng.choice(target)
            field["type"] = rng.choice(SCALAR_TYPES + ["STRUCT"])
            if field["type"] == "STRUCT":
                field.setdefault(
                    "fields",
                    [
                        {
                            "name": unique_name(
                                field.get("fields", []),
                                f"added_{mutation_index}",
                            ),
                            "type": rng.choice(SCALAR_TYPES),
                            "nullable": rng.choice([True, False]),
                        }
                    ],
                )
        elif operation == 2 and target:
            field = rng.choice(target)
            mode = rng.randrange(3)
            if mode == 0:
                field.pop("nullable", None)
            elif mode == 1:
                field["nullable"] = True
            else:
                field["nullable"] = False
        elif operation == 3 and len(target) >= 2:
            rng.shuffle(target)
        elif operation == 4:
            name = unique_name(target, f"added_{mutation_index}")
            target.append(make_field(rng, name, 0, False))
        elif operation == 5 and target:
            parents = [
                field
                for field in target
                if field.get("type") == "STRUCT" and isinstance(
                    field.get("fields"), list
                )
            ]
            if parents:
                parent = rng.choice(parents)
                children = parent["fields"]
                children.append(
                    make_field(
                        rng,
                        unique_name(children, f"child_{mutation_index}"),
                        1,
                        False,
                    )
                )
    return after


def diff_fields(
    before: list[dict[str, Any]],
    after: list[dict[str, Any]],
    prefix: str,
    changes: list[tuple[Any, ...]],
) -> None:
    for old in before:
        path = old["name"] if not prefix else f"{prefix}.{old['name']}"
        new = next((item for item in after if item["name"] == old["name"]), None)
        if new is None:
            changes.append(("removed", path, old.get("type", "")))
            continue
        if old.get("type", "") != new.get("type", ""):
            changes.append(
                (
                    "type_changed",
                    path,
                    old.get("type", ""),
                    new.get("type", ""),
                )
            )
        if (
            "nullable" in old
            and "nullable" in new
            and old["nullable"] != new["nullable"]
        ):
            changes.append(
                (
                    "nullability_changed",
                    path,
                    old["nullable"],
                    new["nullable"],
                )
            )
        diff_fields(
            old.get("fields", []),
            new.get("fields", []),
            path,
            changes,
        )
    before_names = {item["name"] for item in before}
    for new in after:
        if new["name"] not in before_names:
            path = new["name"] if not prefix else f"{prefix}.{new['name']}"
            changes.append(("added", path, new.get("type", "")))


def expected_report(
    before: list[dict[str, Any]],
    after: list[dict[str, Any]],
) -> dict[str, Any]:
    changes: list[tuple[Any, ...]] = []
    diff_fields(before, after, "", changes)
    normalized = []
    breaking = False
    warning = False
    for change in changes:
        kind = change[0]
        if kind == "added":
            severity = "compatible"
        elif kind in {"removed", "type_changed"}:
            severity = "breaking"
            breaking = True
        else:
            before_value, after_value = change[2], change[3]
            if before_value and not after_value:
                severity = "breaking"
                breaking = True
            elif not before_value and after_value:
                severity = "warning"
                warning = True
            else:
                severity = "compatible"
        normalized.append((kind, change[1], severity, *change[2:]))
    overall = "breaking" if breaking else ("warning" if warning else "compatible")
    return {
        "compatible": not breaking,
        "severity": overall,
        "changes": Counter(normalized),
    }


def actual_report(stdout: str) -> dict[str, Any]:
    report = json.loads(stdout)
    changes = []
    for change in report["changes"]:
        kind = change["kind"]
        if kind == "added":
            details = (change["after_type"],)
        elif kind == "removed":
            details = (change["before_type"],)
        elif kind == "type_changed":
            details = (change["before_type"], change["after_type"])
        else:
            details = (
                change["before_nullable"],
                change["after_nullable"],
            )
        changes.append((kind, change["field"], change["severity"], *details))
    return {
        "compatible": report["compatible"],
        "severity": report["severity"],
        "changes": Counter(changes),
    }


def scenarios() -> list[dict[str, Any]]:
    rng = random.Random(20261216)
    result = []
    for index in range(20):
        before = make_schema(rng)
        if index == 0:
            after = copy.deepcopy(before)
        elif index == 1:
            after = copy.deepcopy(before)
            random.Random(99).shuffle(after)
        else:
            after = mutate_schema(rng, before, rng.randint(1, 4))
            if json.dumps(before, sort_keys=True) == json.dumps(
                after, sort_keys=True
            ):
                after.append(
                    {
                        "name": "added_fallback",
                        "type": "STRING",
                        "nullable": True,
                    }
                )
        result.append(
            {
                "name": f"random-{index:02d}",
                "before": before,
                "after": after,
                "expected": expected_report(before, after),
            }
        )
    return result


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="moonlineage-schema-oracle-") as temp:
        root = Path(temp)
        for index, scenario in enumerate(scenarios()):
            before = root / f"{index:02d}-before.json"
            after = root / f"{index:02d}-after.json"
            before.write_text(
                json.dumps({"fields": scenario["before"]}, separators=(",", ":")),
                encoding="utf-8",
            )
            after.write_text(
                json.dumps({"fields": scenario["after"]}, separators=(",", ":")),
                encoding="utf-8",
            )
            result = subprocess.run(
                [
                    args.moon,
                    "run",
                    "cmd/main",
                    "--",
                    "schema-check",
                    str(before),
                    str(after),
                ],
                cwd=ROOT,
                check=False,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
            )
            expected_code = 0 if scenario["expected"]["compatible"] else 3
            if result.returncode != expected_code:
                raise AssertionError(
                    f"{scenario['name']} returned {result.returncode}, "
                    f"expected {expected_code}\n{result.stdout}\n{result.stderr}"
                )
            actual = actual_report(result.stdout)
            if actual != scenario["expected"]:
                raise AssertionError(
                    f"{scenario['name']} mismatch\n"
                    f"expected={scenario['expected']}\nactual={actual}"
                )
    print(
        f"MoonLineage independent schema oracle: {len(scenarios())} scenarios passed"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
