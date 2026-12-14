#!/usr/bin/env python3
"""Independent malformed-input matrix for OpenLineage CLI validation."""

from __future__ import annotations

import argparse
import copy
import json
import subprocess
import tempfile
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]

BASE: dict[str, Any] = {
    "eventType": "COMPLETE",
    "eventTime": "2026-12-13T23:30:00Z",
    "producer": "https://example.com/producer",
    "schemaURL": (
        "https://openlineage.io/spec/2-0-2/"
        "OpenLineage.json#/$defs/RunEvent"
    ),
    "run": {"runId": "11111111-1111-4111-8111-111111111111"},
    "job": {"namespace": "matrix", "name": "job"},
    "inputs": [{"namespace": "matrix", "name": "input"}],
    "outputs": [{"namespace": "matrix", "name": "output"}],
}


def mutated(path: tuple[str, ...], value: Any) -> tuple[dict[str, Any], str]:
    document = copy.deepcopy(BASE)
    target: dict[str, Any] = document
    for key in path[:-1]:
        target = target[key]
    target[path[-1]] = value
    return document, path[-1]


def removed(path: tuple[str, ...]) -> tuple[dict[str, Any], str]:
    document = copy.deepcopy(BASE)
    target: dict[str, Any] = document
    for key in path[:-1]:
        target = target[key]
    del target[path[-1]]
    return document, path[-1]


def cases() -> list[tuple[str, str, str]]:
    values: list[tuple[str, str, str]] = [
        ("root-array", "[]", "$"),
        ("root-string", '"event"', "$"),
        ("root-null", "null", "$"),
        ("duplicate-key", '{"eventType":"START","eventType":"COMPLETE"}', "duplicate"),
        ("truncated-json", '{"eventType":"COMPLETE"', "invalid JSON"),
    ]
    mutations: list[tuple[str, tuple[str, ...] | None, Any, str]] = [
        ("missing-event-type", ("eventType",), None, "eventType"),
        ("numeric-event-type", ("eventType",), 1, "eventType"),
        ("unknown-event-type", ("eventType",), "UNKNOWN", "eventType"),
        ("missing-time", ("eventTime",), None, "eventTime"),
        ("invalid-calendar-time", ("eventTime",), "2026-02-31T10:00:00Z", "eventTime"),
        ("time-without-zone", ("eventTime",), "2026-12-13T10:00:00", "eventTime"),
        ("time-out-of-range", ("eventTime",), "2026-12-13T25:00:00Z", "eventTime"),
        ("numeric-time", ("eventTime",), 1, "eventTime"),
        ("missing-producer", ("producer",), None, "producer"),
        ("blank-producer", ("producer",), "", "producer"),
        ("non-uri-producer", ("producer",), "not a uri", "producer"),
        ("numeric-producer", ("producer",), 1, "producer"),
        ("missing-schema-url", ("schemaURL",), None, "schemaURL"),
        ("wrong-schema-url", ("schemaURL",), "https://example.com/schema", "schemaURL"),
        ("numeric-schema-url", ("schemaURL",), 1, "schemaURL"),
        ("missing-run", ("run",), None, "run"),
        ("run-not-object", ("run",), [], "run"),
        ("missing-run-id", ("run", "runId"), None, "runId"),
        ("invalid-run-id", ("run", "runId"), "bad", "runId"),
        ("numeric-run-id", ("run", "runId"), 1, "runId"),
        ("missing-job", ("job",), None, "job"),
        ("job-not-object", ("job",), [], "job"),
        ("missing-job-namespace", ("job", "namespace"), None, "namespace"),
        ("blank-job-name", ("job", "name"), "", "name"),
        ("inputs-not-array", ("inputs",), {}, "inputs"),
        ("outputs-not-array", ("outputs",), "output", "outputs"),
        ("mixed-family", ("dataset",), {"namespace": "x", "name": "y"}, "both run and dataset"),
        (
            "missing-facet-producer",
            ("run", "facets"),
            {"nominalTime": {"_schemaURL": "https://example.com/facet"}},
            "_producer",
        ),
        (
            "missing-facet-schema",
            ("job", "facets"),
            {"documentation": {"_producer": "https://example.com/producer"}},
            "_schemaURL",
        ),
    ]
    for name, path, value, diagnostic in mutations:
        if value is None:
            document, _ = removed(path)
        else:
            document, _ = mutated(path, value)
        values.append(
            (
                name,
                json.dumps(document, separators=(",", ":")),
                diagnostic,
            )
        )
    return values


def run_cli(moon: str, path: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [moon, "run", "cmd/main", "--", "validate", str(path)],
        cwd=ROOT,
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()

    matrix = cases()
    with tempfile.TemporaryDirectory(prefix="moonlineage-matrix-") as temp:
        root = Path(temp)
        baseline = root / "baseline.json"
        baseline.write_text(json.dumps(BASE), encoding="utf-8")
        result = run_cli(args.moon, baseline)
        if result.returncode != 0:
            raise AssertionError(
                f"baseline event failed:\n{result.stdout}\n{result.stderr}"
            )

        for index, (name, payload, diagnostic) in enumerate(matrix):
            path = root / f"{index:02d}-{name}.json"
            path.write_text(payload, encoding="utf-8")
            result = run_cli(args.moon, path)
            if result.returncode != 2:
                raise AssertionError(
                    f"{name}: expected exit code 2, got {result.returncode}"
                )
            if diagnostic.lower() not in result.stderr.lower():
                raise AssertionError(
                    f"{name}: missing diagnostic {diagnostic!r}: {result.stderr}"
                )

        long_line = root / "long-line.ndjson"
        long_line.write_bytes(b"{" + b" " * 1_048_576 + b"}\n")
        result = run_cli(args.moon, long_line)
        if result.returncode != 2 or "1048576-byte line limit" not in result.stderr:
            raise AssertionError(
                f"long event line was not rejected correctly: {result.stderr}"
            )

        too_many = root / "too-many.ndjson"
        compact = json.dumps(BASE, separators=(",", ":"))
        too_many.write_text("\n".join([compact] * 10_001) + "\n", encoding="utf-8")
        result = run_cli(args.moon, too_many)
        if result.returncode != 2 or "10000-event limit" not in result.stderr:
            raise AssertionError(
                f"event count limit was not enforced correctly: {result.stderr}"
            )

    print(
        f"MoonLineage input matrix: 1 valid, {len(matrix)} malformed, and 2 resource scenarios passed"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
