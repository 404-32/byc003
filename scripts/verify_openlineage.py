#!/usr/bin/env python3
"""Validate MoonLineage output against OpenLineage spec 2.0.2.

The check has two independent parts:
1. JSON Schema 2020-12 validation against the pinned official OpenLineage
   schemas.
2. Construction through the official openlineage-python 1.55.0 consumer
   models, including nested SchemaDatasetFacet fields.
"""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path
from typing import Any

from jsonschema import Draft202012Validator, FormatChecker
from openlineage.client.event_v2 import (
    InputDataset,
    Job,
    OutputDataset,
    Run,
    RunEvent,
    RunState,
)
from openlineage.client.generated.base import JobFacet, OutputDatasetFacet, RunFacet
from openlineage.client.generated.data_quality_metrics_input_dataset import (
    DataQualityMetricsInputDatasetFacet,
)
from openlineage.client.generated.schema_dataset import (
    SchemaDatasetFacet,
    SchemaDatasetFacetFields,
)
from referencing import Registry, Resource

ROOT = Path(__file__).resolve().parents[1]
SPEC_ROOT = ROOT / "compat" / "spec"
OL_SCHEMA_ID = "https://openlineage.io/spec/2-0-2/OpenLineage.json"
SCHEMA_FACET_ID = (
    "https://openlineage.io/spec/facets/1-2-0/SchemaDatasetFacet.json"
)

RFC3339_DATETIME = re.compile(
    r"^([0-9]{4})-([0-9]{2})-([0-9]{2})[Tt]"
    r"([0-9]{2}):([0-9]{2}):([0-9]{2})"
    r"(?:\.([0-9]+))?"
    r"(?:[Zz]|([+-])([0-9]{2}):([0-9]{2}))$"
)
RFC3986_URI = re.compile(
    r"^[A-Za-z][A-Za-z0-9+.-]*:"
    r"(?:[A-Za-z0-9\-._~:/?#\[\]@!$&'()*+,;=]|%[0-9A-Fa-f]{2})*$"
)
FORMAT_CHECKER = FormatChecker()


def is_rfc3339_datetime(value: object) -> bool:
    if not isinstance(value, str):
        return False
    match = RFC3339_DATETIME.fullmatch(value)
    if match is None:
        return False
    year, month, day, hour, minute, second = (
        int(match.group(index)) for index in range(1, 7)
    )
    if month < 1 or month > 12:
        return False
    leap = year % 400 == 0 or (year % 4 == 0 and year % 100 != 0)
    month_lengths = (
        31,
        29 if leap else 28,
        31,
        30,
        31,
        30,
        31,
        31,
        30,
        31,
        30,
        31,
    )
    if day < 1 or day > month_lengths[month - 1]:
        return False
    if hour > 23 or minute > 59 or second > 60:
        return False
    if match.group(8) is not None:
        offset_hour = int(match.group(9))
        offset_minute = int(match.group(10))
        if offset_hour > 23 or offset_minute > 59:
            return False
    return True


def is_rfc3986_uri(value: object) -> bool:
    return isinstance(value, str) and RFC3986_URI.fullmatch(value) is not None


@FORMAT_CHECKER.checks("uri")
def check_uri_format(value: object) -> bool:
    return is_rfc3986_uri(value)


@FORMAT_CHECKER.checks("date-time")
def check_datetime_format(value: object) -> bool:
    return is_rfc3339_datetime(value)


_FORMAT_GUARDS_VERIFIED = False


def ensure_format_guards() -> None:
    """Prove optional jsonschema format plugins cannot silently disable checks."""
    global _FORMAT_GUARDS_VERIFIED
    if _FORMAT_GUARDS_VERIFIED:
        return
    uri_validator = Draft202012Validator(
        {"type": "string", "format": "uri"},
        format_checker=FORMAT_CHECKER,
    )
    for invalid in (":", "1https://example.com", "https://example.com/%ZZ", "https://example.com/\nnext"):
        assert not uri_validator.is_valid(invalid), f"URI guard accepted {invalid!r}"
    assert uri_validator.is_valid("urn:example:producer")

    datetime_validator = Draft202012Validator(
        {"type": "string", "format": "date-time"},
        format_checker=FORMAT_CHECKER,
    )
    for invalid in (
        "2026-02-31T10:00:00Z",
        "2026-12-15T24:00:00Z",
        "2026-12-15T10:00:00",
        "2026-12-15T10:00:00+24:00",
        "２０２６-12-15T10:00:00Z",
    ):
        assert not datetime_validator.is_valid(invalid), (
            f"date-time guard accepted {invalid!r}"
        )
    assert datetime_validator.is_valid("2024-02-29T23:59:60Z")
    assert datetime_validator.is_valid("2026-12-15T10:00:00.1234567890Z")
    _FORMAT_GUARDS_VERIFIED = True


def load_json(path: Path) -> dict[str, Any]:
    with path.open(encoding="utf-8") as file:
        return json.load(file)


def validate_with_official_schema(
    document: dict[str, Any],
    event_definition: str = "RunEvent",
) -> None:
    ensure_format_guards()
    openlineage = load_json(SPEC_ROOT / "OpenLineage.json")
    schema_facet = load_json(SPEC_ROOT / "SchemaDatasetFacet.json")
    registry = Registry().with_resources(
        [
            (OL_SCHEMA_ID, Resource.from_contents(openlineage)),
            (SCHEMA_FACET_ID, Resource.from_contents(schema_facet)),
        ]
    )
    validator = Draft202012Validator(
        {"$ref": f"{OL_SCHEMA_ID}#/$defs/{event_definition}"},
        registry=registry,
        format_checker=FORMAT_CHECKER,
    )
    errors = sorted(validator.iter_errors(document), key=lambda error: list(error.path))
    if errors:
        details = "\n".join(
            f"- {list(error.path)}: {error.message}" for error in errors
        )
        raise AssertionError(f"official OpenLineage validation failed:\n{details}")


def require_facet_metadata(facets: Any, path: str) -> None:
    if facets is None:
        return
    assert isinstance(facets, dict), f"{path} must be an object"
    for name, payload in facets.items():
        assert isinstance(payload, dict), f"{path}.{name} must be an object"
        for key in ("_producer", "_schemaURL"):
            assert isinstance(payload.get(key), str), (
                f"{path}.{name}.{key} must be a string"
            )
            assert payload[key], f"{path}.{name}.{key} must not be empty"


def schema_fields(values: list[dict[str, Any]], path: str) -> list[SchemaDatasetFacetFields]:
    result: list[SchemaDatasetFacetFields] = []
    for index, value in enumerate(values):
        child_path = f"{path}[{index}]"
        assert isinstance(value.get("name"), str), f"{child_path}.name is required"
        result.append(
            SchemaDatasetFacetFields(
                name=value["name"],
                type=value.get("type"),
                description=value.get("description"),
                ordinal_position=value.get("ordinal_position"),
                fields=schema_fields(value.get("fields", []), f"{child_path}.fields"),
            )
        )
    return result


def generic_facet(facet_type: type[Any], payload: dict[str, Any]) -> Any:
    base = facet_type(producer=payload["_producer"])
    extra = {
        key: value
        for key, value in payload.items()
        if key not in {"_producer", "_schemaURL"}
    }
    return base.with_additional_properties(**extra)


def build_consumer_event(document: dict[str, Any]) -> RunEvent:
    run_facets = {
        key: generic_facet(RunFacet, value)
        for key, value in document["run"].get("facets", {}).items()
    }
    job_facets = {
        key: generic_facet(JobFacet, value)
        for key, value in document["job"].get("facets", {}).items()
    }

    def input_dataset(value: dict[str, Any]) -> InputDataset:
        require_facet_metadata(value.get("facets"), "input.facets")
        require_facet_metadata(value.get("inputFacets"), "input.inputFacets")
        input_facets = {}
        metrics = value.get("inputFacets", {}).get("dataQualityMetrics")
        if metrics is not None:
            input_facets["dataQualityMetrics"] = DataQualityMetricsInputDatasetFacet(
                producer=metrics["_producer"],
                rowCount=metrics.get("rowCount"),
                columnMetrics=metrics.get("columnMetrics", {}),
            )
        return InputDataset(
            namespace=value["namespace"],
            name=value["name"],
            facets={},
            inputFacets=input_facets,
        )

    def output_dataset(value: dict[str, Any]) -> OutputDataset:
        require_facet_metadata(value.get("facets"), "output.facets")
        require_facet_metadata(value.get("outputFacets"), "output.outputFacets")
        schema_payload = value.get("facets", {}).get("schema")
        facets = {}
        if schema_payload is not None:
            facets["schema"] = SchemaDatasetFacet(
                producer=schema_payload["_producer"],
                fields=schema_fields(
                    schema_payload.get("fields", []),
                    "output.facets.schema.fields",
                ),
            )
        output_facets = {
            key: generic_facet(OutputDatasetFacet, payload)
            for key, payload in value.get("outputFacets", {}).items()
        }
        return OutputDataset(
            namespace=value["namespace"],
            name=value["name"],
            facets=facets,
            outputFacets=output_facets,
        )

    return RunEvent(
        eventTime=document["eventTime"],
        producer=document["producer"],
        eventType=RunState(document["eventType"]),
        run=Run(runId=document["run"]["runId"], facets=run_facets),
        job=Job(
            namespace=document["job"]["namespace"],
            name=document["job"]["name"],
            facets=job_facets,
        ),
        inputs=[input_dataset(value) for value in document.get("inputs", [])],
        outputs=[output_dataset(value) for value in document.get("outputs", [])],
    )


def main() -> int:
    if len(sys.argv) != 3:
        print(
            "usage: verify_openlineage.py <canonical-input.json> <moonlineage-output.json>",
            file=sys.stderr,
        )
        return 2
    canonical = load_json(Path(sys.argv[1]))
    roundtrip = load_json(Path(sys.argv[2]))
    validate_with_official_schema(canonical)
    validate_with_official_schema(roundtrip)
    if canonical != roundtrip:
        raise AssertionError("MoonLineage changed JSON data during round trip")
    event = build_consumer_event(roundtrip)
    assert event.eventType is RunState.COMPLETE
    assert len(event.outputs) == 1
    assert "schema" in event.outputs[0].facets
    print("OpenLineage 2.0.2 schema validation: passed")
    print("Independent URI and RFC 3339 format guards: passed")
    print("openlineage-python 1.55.0 consumer reconstruction: passed")
    print("MoonLineage lossless RunEvent round trip: passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
