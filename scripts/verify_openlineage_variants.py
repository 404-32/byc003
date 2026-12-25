#!/usr/bin/env python3
"""Validate DatasetEvent and JobEvent through schema and consumer models."""

from __future__ import annotations

import sys
from pathlib import Path

from openlineage.client.event_v2 import (
    DatasetEvent,
    InputDataset,
    Job,
    JobEvent,
    OutputDataset,
    StaticDataset,
)
from openlineage.client.generated.base import (
    DatasetFacet,
    InputDatasetFacet,
    JobFacet,
    OutputDatasetFacet,
)
from openlineage.client.serde import Serde

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

from verify_openlineage import generic_facet, load_json, validate_with_official_schema


def reconstruct_facets(
    payloads: dict[str, dict[str, object]], facet_type: type[object]
) -> dict[str, object]:
    return {
        name: generic_facet(facet_type, payload)
        for name, payload in payloads.items()
    }

def main() -> int:
    if len(sys.argv) != 3:
        raise SystemExit(
            "usage: verify_openlineage_variants.py <input-directory> <output-directory>"
        )
    input_dir = Path(sys.argv[1])
    output_dir = Path(sys.argv[2])

    dataset_input = load_json(input_dir / "dataset-event.json")
    dataset_output = load_json(output_dir / "dataset-event.json")
    validate_with_official_schema(dataset_input, "DatasetEvent")
    validate_with_official_schema(dataset_output, "DatasetEvent")
    if dataset_input != dataset_output:
        raise AssertionError("MoonLineage changed DatasetEvent JSON")
    ds = dataset_output["dataset"]
    dataset = StaticDataset(
        namespace=ds["namespace"],
        name=ds["name"],
        facets=reconstruct_facets(ds.get("facets", {}), DatasetFacet),
    )
    DatasetEvent(
        eventTime=dataset_output["eventTime"],
        producer=dataset_output["producer"],
        dataset=dataset,
    )
    dataset_dict = Serde.to_dict(dataset)
    if (
        dataset_dict["facets"]["documentation"]["description"]
        != "Catalog metadata for raw orders."
        or dataset_dict["facets"]["documentation"]["x_custom"]
        != "preserved-dataset-facet"
    ):
        raise AssertionError("DatasetEvent consumer did not reconstruct dataset facets")

    job_input = load_json(input_dir / "job-event.json")
    job_output = load_json(output_dir / "job-event.json")
    validate_with_official_schema(job_input, "JobEvent")
    validate_with_official_schema(job_output, "JobEvent")
    if job_input != job_output:
        raise AssertionError("MoonLineage changed JobEvent JSON")
    job = job_output["job"]

    def input_dataset(value: dict[str, object]) -> InputDataset:
        return InputDataset(
            namespace=value["namespace"],
            name=value["name"],
            facets=reconstruct_facets(value.get("facets", {}), DatasetFacet),
            inputFacets=reconstruct_facets(
                value.get("inputFacets", {}), InputDatasetFacet
            ),
        )

    def output_dataset(value: dict[str, object]) -> OutputDataset:
        return OutputDataset(
            namespace=value["namespace"],
            name=value["name"],
            facets=reconstruct_facets(value.get("facets", {}), DatasetFacet),
            outputFacets=reconstruct_facets(
                value.get("outputFacets", {}), OutputDatasetFacet
            ),
        )

    job_consumer = Job(
        namespace=job["namespace"],
        name=job["name"],
        facets=reconstruct_facets(job.get("facets", {}), JobFacet),
    )
    inputs = [input_dataset(value) for value in job_output.get("inputs", [])]
    outputs = [output_dataset(value) for value in job_output.get("outputs", [])]
    JobEvent(
        eventTime=job_output["eventTime"],
        producer=job_output["producer"],
        job=job_consumer,
        inputs=inputs,
        outputs=outputs,
    )
    job_dict = Serde.to_dict(job_consumer)
    if (
        job_dict["facets"]["documentation"]["x_custom"]
        != "preserved-job-facet"
    ):
        raise AssertionError("JobEvent consumer did not reconstruct job facets")
    if (
        Serde.to_dict(inputs[0])["inputFacets"]["customInput"]["x_custom"]
        != "preserved-input-facet"
        or Serde.to_dict(outputs[0])["facets"]["documentation"]["x_custom"]
        != "preserved-output-dataset-facet"
        or Serde.to_dict(outputs[0])["outputFacets"]["customOutput"]["x_custom"]
        != "preserved-output-facet"
    ):
        raise AssertionError(
            "JobEvent consumer did not reconstruct input/output facet containers"
        )
    print("DatasetEvent schema/consumer/lossless checks: passed")
    print("JobEvent schema/consumer/lossless checks: passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
