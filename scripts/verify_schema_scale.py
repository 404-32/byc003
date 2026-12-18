#!/usr/bin/env python3
"""Verify wide SchemaDatasetFacets stay linear and preserve metadata."""

from __future__ import annotations

import argparse
import json
import subprocess
import tempfile
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
FIELD_COUNT = 30_000
MAX_LINE_BYTES = 1_048_576
TIMEOUT_SECONDS = 20
SCENARIOS = (
    "wide-schema-validate-roundtrip",
    "wide-schema-noop-compatibility",
    "wide-schema-duplicate-rejection",
)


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
            timeout=TIMEOUT_SECONDS,
        )
    except subprocess.TimeoutExpired as error:
        raise AssertionError(
            f"{SCENARIOS[0]}: exceeded {TIMEOUT_SECONDS}s scale guard"
        ) from error


def wide_fields() -> list[dict[str, Any]]:
    fields: list[dict[str, Any]] = [
        {"name": f"f{index:05d}", "type": "LONG"}
        for index in range(FIELD_COUNT)
    ]
    fields[0]["description"] = "wide schema primary key"
    fields[0]["ordinal_position"] = 1
    fields[-1] = {
        "name": fields[-1]["name"],
        "type": "STRUCT",
        "fields": [
            {
                "name": "nested_id",
                "type": "LONG",
                "nullable": False,
            }
        ],
    }
    return fields


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    args = parser.parse_args()

    fields = wide_fields()
    event = {
        "eventType": "COMPLETE",
        "eventTime": "2026-12-18T10:00:00Z",
        "producer": "https://example.com/producer",
        "schemaURL": (
            "https://openlineage.io/spec/2-0-2/"
            "OpenLineage.json#/$defs/RunEvent"
        ),
        "run": {
            "runId": "11111111-1111-4111-8111-111111111111",
        },
        "job": {"namespace": "scale", "name": "wide-schema"},
        "inputs": [
            {
                "namespace": "scale",
                "name": "wide-data",
                "facets": {
                    "schema": {
                        "_producer": "https://example.com/producer",
                        "_schemaURL": (
                            "https://openlineage.io/spec/facets/1-2-0/"
                            "SchemaDatasetFacet.json#/$defs/SchemaDatasetFacet"
                        ),
                        "fields": fields,
                    }
                },
            }
        ],
    }
    event_text = json.dumps(event, separators=(",", ":"))
    if len(event_text.encode("utf-8")) > MAX_LINE_BYTES:
        raise AssertionError("wide-schema fixture exceeded the 1 MiB line limit")

    with tempfile.TemporaryDirectory(prefix="moonlineage-schema-scale-") as temp:
        root = Path(temp)
        event_path = root / "wide-event.ndjson"
        roundtrip_path = root / "wide-roundtrip.ndjson"
        schema_path = root / "wide-schema.json"
        duplicate_path = root / "wide-duplicate-schema.json"
        event_path.write_text(event_text, encoding="utf-8")
        schema_path.write_text(
            json.dumps({"fields": fields}, separators=(",", ":")),
            encoding="utf-8",
        )
        duplicate_path.write_text(
            json.dumps(
                {"fields": [*fields, fields[0]]},
                separators=(",", ":"),
            ),
            encoding="utf-8",
        )

        validate = run_cli(args.moon, ["validate", str(event_path)])
        if validate.returncode != 0:
            raise AssertionError(
                f"wide validate failed:\n{validate.stdout}\n{validate.stderr}"
            )
        if (
            validate.stdout.strip()
            != "valid: 1 events, 1 run events, 1 jobs, 1 datasets"
        ):
            raise AssertionError(
                f"wide validate summary mismatch: {validate.stdout!r}"
            )

        roundtrip = run_cli(
            args.moon,
            ["roundtrip", str(event_path), str(roundtrip_path)],
        )
        if roundtrip.returncode != 0:
            raise AssertionError(
                f"wide roundtrip failed:\n"
                f"{roundtrip.stdout}\n{roundtrip.stderr}"
            )
        if json.loads(roundtrip_path.read_text(encoding="utf-8")) != event:
            raise AssertionError("wide-schema roundtrip changed event content")

        compatibility = run_cli(
            args.moon,
            ["schema-check", str(schema_path), str(schema_path)],
        )
        if compatibility.returncode != 0:
            raise AssertionError(
                f"wide schema-check failed:\n"
                f"{compatibility.stdout}\n{compatibility.stderr}"
            )
        report = json.loads(compatibility.stdout)
        if report.get("compatible") is not True or report.get("changes") != []:
            raise AssertionError(f"wide no-op report mismatch: {report!r}")

        duplicate = run_cli(
            args.moon,
            ["schema-check", str(duplicate_path), str(duplicate_path)],
        )
        if duplicate.returncode != 2 or duplicate.stdout != "":
            raise AssertionError(
                "wide duplicate schema must fail cleanly without partial output"
            )
        if "duplicate field 'f00000'" not in duplicate.stderr:
            raise AssertionError(
                f"wide duplicate diagnostic missing: {duplicate.stderr!r}"
            )

    print(
        "MoonLineage wide-schema scale: "
        f"{FIELD_COUNT} fields; validate, lossless roundtrip, no-op "
        "compatibility, and duplicate rejection passed"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
