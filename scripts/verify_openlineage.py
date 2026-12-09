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


def load_json(path: Path) -> dict[str, Any]:
    with path.open(encoding="utf-8") as file:
        return json.load(file)


def validate_with_official_schema(
    document: dict[str, Any],
    event_definition: str = "RunEvent",
) -> None:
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
        format_checker=FormatChecker(),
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
    print("openlineage-python 1.55.0 consumer reconstruction: passed")
    print("MoonLineage lossless RunEvent round trip: passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
