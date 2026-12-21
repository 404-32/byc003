#!/usr/bin/env python3
"""Validate MoonLineage output against OpenLineage spec 2.0.2.

The check has two independent parts:
1. JSON Schema 2020-12 validation against the pinned official OpenLineage
   schemas.
2. Construction through the official openlineage-python 1.55.0 consumer
   models, including nested SchemaDatasetFacet fields.
"""

from __future__ import annotations

import ipaddress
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
URI_SCHEME = re.compile(r"^[A-Za-z][A-Za-z0-9+.-]*:")
URI_PCT = r"%[0-9A-Fa-f]{2}"
URI_UNRESERVED = r"A-Za-z0-9\-._~"
URI_SUBDELIMS = r"!$&'()*+,;="
URI_PCHAR = rf"(?:[{URI_UNRESERVED}{URI_SUBDELIMS}:@]|{URI_PCT})"
URI_PATH = re.compile(rf"^(?:{URI_PCHAR}|/)*$")
URI_QUERY = re.compile(rf"^(?:{URI_PCHAR}|[/?])*$")
URI_USERINFO = re.compile(rf"^(?:[{URI_UNRESERVED}{URI_SUBDELIMS}:]|{URI_PCT})*$")
URI_REG_NAME = re.compile(rf"^(?:[{URI_UNRESERVED}{URI_SUBDELIMS}]|{URI_PCT})*$")
URI_ZONE_ID = re.compile(rf"^(?:[{URI_UNRESERVED}]|{URI_PCT})+$")
URI_IPV_FUTURE = re.compile(
    rf"^v[0-9A-Fa-f]+\.(?:[{URI_UNRESERVED}{URI_SUBDELIMS}:])+$",
    re.IGNORECASE,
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


def valid_ip_literal(literal: str) -> bool:
    if URI_IPV_FUTURE.fullmatch(literal) is not None:
        return True
    address = literal
    if "%25" in literal:
        address, separator, zone = literal.partition("%25")
        if not separator or URI_ZONE_ID.fullmatch(zone) is None:
            return False
    try:
        ipaddress.IPv6Address(address)
    except ValueError:
        return False
    return True


def valid_authority(authority: str) -> bool:
    if authority.count("@") > 1:
        return False
    host_port = authority
    if "@" in authority:
        userinfo, host_port = authority.split("@", 1)
        if URI_USERINFO.fullmatch(userinfo) is None:
            return False
    if host_port.startswith("["):
        close = host_port.find("]")
        if close < 0 or not valid_ip_literal(host_port[1:close]):
            return False
        suffix = host_port[close + 1 :]
        return suffix == "" or re.fullmatch(r":[0-9]*", suffix) is not None
    if ":" in host_port:
        if host_port.count(":") != 1:
            return False
        host, port = host_port.split(":", 1)
        if re.fullmatch(r"[0-9]*", port) is None:
            return False
    else:
        host = host_port
    return URI_REG_NAME.fullmatch(host) is not None


def is_rfc3986_uri(value: object) -> bool:
    if not isinstance(value, str) or not value.isascii():
        return False
    scheme = URI_SCHEME.match(value)
    if scheme is None:
        return False
    rest = value[scheme.end() :]
    fragment = None
    if "#" in rest:
        before_fragment, fragment = rest.split("#", 1)
        if "#" in fragment or URI_QUERY.fullmatch(fragment) is None:
            return False
    else:
        before_fragment = rest
    query = None
    if "?" in before_fragment:
        hierarchy, query = before_fragment.split("?", 1)
        if URI_QUERY.fullmatch(query) is None:
            return False
    else:
        hierarchy = before_fragment
    if hierarchy.startswith("//"):
        after_authority = hierarchy[2:]
        slash = after_authority.find("/")
        if slash >= 0:
            authority = after_authority[:slash]
            path = after_authority[slash:]
        else:
            authority = after_authority
            path = ""
        return valid_authority(authority) and URI_PATH.fullmatch(path) is not None
    return URI_PATH.fullmatch(hierarchy) is not None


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
    for invalid in (
        ":",
        "1https://example.com",
        "https://example.com/%ZZ",
        "https://example.com/\nnext",
        "https://example.com:abc",
        "https://example.com/#a#b",
        "https://[2001:db8::1/path",
        "https://user@host@example.com/path",
        "https://[1:2]/",
        "https://[1:2:3:4:5:6:7:8:9]/",
        "https://[::01.2.3.4]/",
    ):
        assert not uri_validator.is_valid(invalid), f"URI guard accepted {invalid!r}"
    for valid in (
        "urn:example:producer",
        "https://user:pass@[2001:db8::1]:443/a%20b?x=1&y=2#frag",
        "https://[v1.fe80::a+en1]:8443/path",
        "https://[::ffff:192.168.1.1]/",
        "https://[fe80::1%25eth0]/",
        "file:///tmp/a",
        "mailto:user@example.com",
    ):
        assert uri_validator.is_valid(valid), f"URI guard rejected {valid!r}"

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
