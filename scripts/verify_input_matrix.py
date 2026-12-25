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
        ("producer-missing-scheme", ("producer",), ":", "producer"),
        (
            "producer-leading-digit-scheme",
            ("producer",),
            "1https://example.com",
            "producer",
        ),
        (
            "producer-malformed-percent",
            ("producer",),
            "https://example.com/%ZZ",
            "producer",
        ),
        (
            "producer-newline",
            ("producer",),
            "https://example.com/\nnext",
            "producer",
        ),
        (
            "producer-invalid-port",
            ("producer",),
            "https://example.com:abc",
            "producer",
        ),
        (
            "producer-multiple-fragments",
            ("producer",),
            "https://example.com/#a#b",
            "producer",
        ),
        (
            "producer-unmatched-ipv6-bracket",
            ("producer",),
            "https://[2001:db8::1/path",
            "producer",
        ),
        (
            "producer-multiple-userinfo",
            ("producer",),
            "https://user@host@example.com/path",
            "producer",
        ),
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
        ("numeric-job", ("job",), 1, "job"),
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
        (
            "schema-field-description-type",
            ("outputs",),
            [
                {
                    "namespace": "matrix",
                    "name": "output",
                    "facets": {
                        "schema": {
                            "_producer": "https://example.com/producer",
                            "_schemaURL": (
                                "https://openlineage.io/spec/facets/1-2-0/"
                                "SchemaDatasetFacet.json#/$defs/"
                                "SchemaDatasetFacet"
                            ),
                            "fields": [
                                {
                                    "name": "id",
                                    "type": "LONG",
                                    "description": 7,
                                }
                            ],
                        }
                    },
                }
            ],
            "description",
        ),
        (
            "schema-field-ordinal-type",
            ("outputs",),
            [
                {
                    "namespace": "matrix",
                    "name": "output",
                    "facets": {
                        "schema": {
                            "_producer": "https://example.com/producer",
                            "_schemaURL": (
                                "https://openlineage.io/spec/facets/1-2-0/"
                                "SchemaDatasetFacet.json#/$defs/"
                                "SchemaDatasetFacet"
                            ),
                            "fields": [
                                {
                                    "name": "id",
                                    "type": "LONG",
                                    "ordinal_position": 1.5,
                                }
                            ],
                        }
                    },
                }
            ],
            "ordinal_position",
        ),
        (
            "job-facet-deleted-type",
            ("job", "facets"),
            {
                "custom": {
                    "_producer": "https://example.com/producer",
                    "_schemaURL": "https://example.com/facet",
                    "_deleted": "yes",
                }
            },
            "_deleted",
        ),
        (
            "dataset-facet-deleted-type",
            ("outputs",),
            [
                {
                    "namespace": "matrix",
                    "name": "output",
                    "facets": {
                        "custom": {
                            "_producer": "https://example.com/producer",
                            "_schemaURL": "https://example.com/facet",
                            "_deleted": 1,
                        }
                    },
                }
            ],
            "_deleted",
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
    precision_document = copy.deepcopy(BASE)
    precision_document["outputs"] = [
        {
            "namespace": "matrix",
            "name": "output",
            "facets": {
                "schema": {
                    "_producer": "https://example.com/producer",
                    "_schemaURL": (
                        "https://openlineage.io/spec/facets/1-2-0/"
                        "SchemaDatasetFacet.json#/$defs/"
                        "SchemaDatasetFacet"
                    ),
                    "fields": [
                        {
                            "name": "id",
                            "type": "LONG",
                            "ordinal_position": "ORDINAL_PRECISION_SENTINEL",
                        }
                    ],
                }
            },
        }
    ]
    precision_payload = json.dumps(
        precision_document, separators=(",", ":")
    ).replace('"ORDINAL_PRECISION_SENTINEL"', "9007199254740992.5")
    values.append(
        (
            "schema-field-ordinal-precision",
            precision_payload,
            "ordinal_position",
        )
    )
    return values


def run_cli_args(
    moon: str,
    arguments: list[str],
    mode_args: list[str],
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [moon, "run", *mode_args, "cmd/main", "--", *arguments],
        cwd=ROOT,
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )


def run_cli(
    moon: str,
    path: Path,
    mode_args: list[str],
) -> subprocess.CompletedProcess[str]:
    return run_cli_args(moon, ["validate", str(path)], mode_args)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    parser.add_argument(
        "--debug",
        action="store_true",
        help="measure debug execution instead of the default release profile",
    )
    args = parser.parse_args()
    mode_args = ["--debug"] if args.debug else ["--release"]

    matrix = cases()
    with tempfile.TemporaryDirectory(prefix="moonlineage-matrix-") as temp:
        root = Path(temp)
        baseline = root / "baseline.json"
        baseline.write_text(json.dumps(BASE), encoding="utf-8")
        result = run_cli(args.moon, baseline, mode_args)
        if result.returncode != 0:
            raise AssertionError(
                f"baseline event failed:\n{result.stdout}\n{result.stderr}"
            )
        extension_event = copy.deepcopy(BASE)
        extension_event["dataset"] = {"namespace": "matrix", "name": "extension"}
        extension_path = root / "run-dataset-extension.json"
        extension_path.write_text(
            json.dumps(extension_event, separators=(",", ":")),
            encoding="utf-8",
        )
        result = run_cli(args.moon, extension_path, mode_args)
        if result.returncode != 0 or "valid: 1 events" not in result.stdout:
            raise AssertionError(
                "a schema-valid RunEvent dataset extension must be accepted: "
                f"{result.stdout}\n{result.stderr}"
            )
        extension_roundtrip = root / "run-dataset-extension.roundtrip.json"
        result = run_cli_args(
            args.moon,
            ["roundtrip", str(extension_path), str(extension_roundtrip)],
            mode_args,
        )
        if (
            result.returncode != 0
            or json.loads(extension_roundtrip.read_text(encoding="utf-8"))
            != extension_event
        ):
            raise AssertionError(
                "RunEvent dataset extension changed during round trip: "
                f"{result.stdout}\n{result.stderr}"
            )

        for index, (name, payload, diagnostic) in enumerate(matrix):
            path = root / f"{index:02d}-{name}.json"
            path.write_text(payload, encoding="utf-8")
            result = run_cli(args.moon, path, mode_args)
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
        result = run_cli(args.moon, long_line, mode_args)
        if result.returncode != 2 or "1048576-byte line limit" not in result.stderr:
            raise AssertionError(
                f"long event line was not rejected correctly: {result.stderr}"
            )

        padded_event = root / "whitespace-padded-line.ndjson"
        compact_baseline = json.dumps(BASE, separators=(",", ":")).encode(
            "utf-8"
        )
        padded_event.write_bytes(
            b" " * 1_048_576 + compact_baseline + b" \n"
        )
        result = run_cli(args.moon, padded_event, mode_args)
        if (
            result.returncode != 2
            or "1048576-byte line limit" not in result.stderr
        ):
            raise AssertionError(
                "whitespace padding bypassed the raw event-line byte limit: "
                f"{result.stderr}"
            )

        blank_padded = root / "blank-whitespace-line.ndjson"
        blank_padded.write_bytes(
            compact_baseline + b"\n" + b" " * 1_048_577 + b"\n"
        )
        result = run_cli(args.moon, blank_padded, mode_args)
        if (
            result.returncode != 2
            or "line 2: exceeds the 1048576-byte line limit"
            not in result.stderr
        ):
            raise AssertionError(
                "overlong whitespace-only line bypassed the raw line limit: "
                f"{result.stderr}"
            )

        blank_flood = root / "blank-line-flood.ndjson"
        blank_flood.write_bytes(b"\n" * 5_000_000)
        result = run_cli(args.moon, blank_flood, mode_args)
        if (
            result.returncode != 2
            or "input contains no OpenLineage events" not in result.stderr
        ):
            raise AssertionError(
                "blank-line flood must fail as an empty event stream without "
                f"materializing a split array: {result.stderr}"
            )

        exact_event = copy.deepcopy(BASE)
        exact_event["x-padding"] = ""
        exact_overhead = len(
            json.dumps(exact_event, separators=(",", ":")).encode("utf-8")
        )
        exact_event["x-padding"] = "a" * (1_048_576 - exact_overhead)
        exact_payload = json.dumps(exact_event, separators=(",", ":")).encode(
            "utf-8"
        )
        if len(exact_payload) != 1_048_576:
            raise AssertionError(
                f"exact boundary fixture has {len(exact_payload)} bytes"
            )
        exact_line = root / "exact-line.ndjson"
        exact_line.write_bytes(exact_payload)
        result = run_cli(args.moon, exact_line, mode_args)
        if result.returncode != 0:
            raise AssertionError(
                "a valid event of exactly 1048576 bytes must pass: "
                f"{result.stderr}"
            )
        exact_crlf = root / "exact-line-crlf.ndjson"
        exact_crlf.write_bytes(exact_payload + b"\r\n")
        result = run_cli(args.moon, exact_crlf, mode_args)
        if result.returncode != 0:
            raise AssertionError(
                "CRLF must not count against the exact 1048576-byte event line: "
                f"{result.stderr}"
            )

        multibyte_event = copy.deepcopy(BASE)
        multibyte_event["x-padding"] = "中" * 350_000
        multibyte_payload = json.dumps(
            multibyte_event,
            ensure_ascii=False,
            separators=(",", ":"),
        ).encode("utf-8")
        if not (
            len(multibyte_payload) > 1_048_576
            and len(multibyte_payload.decode("utf-8")) <= 1_048_576
        ):
            raise AssertionError(
                "multibyte fixture must exceed the byte limit but not the "
                "UTF-16 code-unit count"
            )
        multibyte_line = root / "multibyte-line.ndjson"
        multibyte_line.write_bytes(multibyte_payload)
        result = run_cli(args.moon, multibyte_line, mode_args)
        if result.returncode != 2 or "1048576-byte line limit" not in result.stderr:
            raise AssertionError(
                "UTF-8 byte line limit was not enforced for multibyte input: "
                f"{result.stderr}"
            )

        too_many = root / "too-many.ndjson"
        compact = json.dumps(BASE, separators=(",", ":"))
        too_many.write_text("\n".join([compact] * 10_001) + "\n", encoding="utf-8")
        result = run_cli(args.moon, too_many, mode_args)
        if result.returncode != 2 or "10000-event limit" not in result.stderr:
            raise AssertionError(
                f"event count limit was not enforced correctly: {result.stderr}"
            )

        max_many = root / "max-many.ndjson"
        max_many.write_text("\n".join([compact] * 10_000) + "\n", encoding="utf-8")
        result = run_cli(args.moon, max_many, mode_args)
        if result.returncode != 0:
            raise AssertionError(
                f"exactly 10000 NDJSON events must pass: {result.stderr}"
            )
        if "valid: 10000 events, 1 run events" not in result.stdout:
            raise AssertionError(
                f"validation summary undercounted input events: {result.stdout}"
            )
        max_roundtrip = root / "max-many.roundtrip.ndjson"
        result = run_cli_args(
            args.moon,
            ["roundtrip", str(max_many), str(max_roundtrip)],
            mode_args,
        )
        if (
            result.returncode != 0
            or "roundtrip: 10000 OpenLineage events" not in result.stdout
        ):
            raise AssertionError(
                f"10000-event roundtrip failed:\n{result.stdout}\n{result.stderr}"
            )
        returned_lines = [
            line
            for line in max_roundtrip.read_text(encoding="utf-8").splitlines()
            if line.strip()
        ]
        if returned_lines != [compact] * 10_000:
            raise AssertionError(
                "10000-event roundtrip changed event content or order"
            )

        snapshot_event = {
            "eventTime": "2026-12-15T23:00:00Z",
            "producer": "https://example.com/producer",
            "schemaURL": (
                "https://openlineage.io/spec/2-0-2/"
                "OpenLineage.json#/$defs/DatasetEvent"
            ),
            "dataset": {"namespace": "matrix", "name": "catalog"},
        }
        too_many_snapshot = root / "too-many.snapshot.json"
        too_many_snapshot.write_text(
            json.dumps(
                {
                    "schema": "moonlineage.snapshot.v1",
                    "openlineageSpecVersion": "2.0.2",
                    "events": [snapshot_event] * 10_001,
                },
                separators=(",", ":"),
            ),
            encoding="utf-8",
        )
        result = run_cli_args(
            args.moon,
            ["replay", str(too_many_snapshot)],
            mode_args,
        )
        if result.returncode != 2 or "10000-event limit" not in result.stderr:
            raise AssertionError(
                "snapshot replay bypassed the event-count limit: "
                f"{result.stderr}"
            )

        max_snapshot = root / "max-many.snapshot.json"
        max_snapshot.write_text(
            json.dumps(
                {
                    "schema": "moonlineage.snapshot.v1",
                    "openlineageSpecVersion": "2.0.2",
                    "events": [snapshot_event] * 10_000,
                },
                separators=(",", ":"),
            ),
            encoding="utf-8",
        )
        result = run_cli_args(
            args.moon,
            ["replay", str(max_snapshot)],
            mode_args,
        )
        if result.returncode != 0:
            raise AssertionError(
                f"exactly 10000 snapshot events must pass: {result.stderr}"
            )

        unique_many = root / "unique-many.ndjson"
        with unique_many.open("w", encoding="utf-8") as stream:
            for index in range(10_000):
                item = copy.deepcopy(BASE)
                item["run"]["runId"] = (
                    f"{index + 1:08x}-1111-4111-8111-111111111111"
                )
                stream.write(json.dumps(item, separators=(",", ":")) + "\n")
        unique_snapshot = root / "unique-many.snapshot.json"
        result = run_cli_args(
            args.moon,
            ["snapshot", str(unique_many), str(unique_snapshot)],
            mode_args,
        )
        if result.returncode != 0:
            raise AssertionError(
                f"10000 unique snapshot build failed: {result.stderr}"
            )
        overflow_event = copy.deepcopy(BASE)
        overflow_event["run"]["runId"] = (
            "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        )
        overflow_path = root / "overflow.ndjson"
        overflow_path.write_text(
            json.dumps(overflow_event, separators=(",", ":")) + "\n",
            encoding="utf-8",
        )
        overflow_snapshot = root / "overflow.snapshot.json"
        result = run_cli_args(
            args.moon,
            [
                "snapshot-update",
                str(unique_snapshot),
                str(overflow_path),
                str(overflow_snapshot),
            ],
            mode_args,
        )
        if (
            result.returncode != 2
            or "10000-event limit" not in result.stderr
            or overflow_snapshot.exists()
        ):
            raise AssertionError(
                "snapshot update bypassed the combined event-count limit: "
                f"{result.stderr}"
            )

        deep_event = root / "deep-event.ndjson"
        deep_payload = (
            compact[:-1] + ',"x-deep":' + "[" * 300 + "]" * 300 + "}"
        )
        deep_event.write_text(deep_payload, encoding="utf-8")
        result = run_cli(args.moon, deep_event, mode_args)
        if result.returncode != 2 or "256-level limit" not in result.stderr:
            raise AssertionError(
                f"deep JSON event was not rejected safely: {result.stderr}"
            )

    print(
        f"MoonLineage input matrix: 1 valid baseline, 4 accepted boundary cases, "
        f"1 max-scale roundtrip, {len(matrix)} malformed, and "
        "9 resource-limit failures passed"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
