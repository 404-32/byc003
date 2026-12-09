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

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

from verify_openlineage import load_json, validate_with_official_schema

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
    DatasetEvent(
        eventTime=dataset_output["eventTime"],
        producer=dataset_output["producer"],
        dataset=StaticDataset(namespace=ds["namespace"], name=ds["name"]),
    )

    job_input = load_json(input_dir / "job-event.json")
    job_output = load_json(output_dir / "job-event.json")
    validate_with_official_schema(job_input, "JobEvent")
    validate_with_official_schema(job_output, "JobEvent")
    if job_input != job_output:
        raise AssertionError("MoonLineage changed JobEvent JSON")
    job = job_output["job"]
    JobEvent(
        eventTime=job_output["eventTime"],
        producer=job_output["producer"],
        job=Job(namespace=job["namespace"], name=job["name"]),
        inputs=[
            InputDataset(namespace=value["namespace"], name=value["name"])
            for value in job_output.get("inputs", [])
        ],
        outputs=[
            OutputDataset(namespace=value["namespace"], name=value["name"])
            for value in job_output.get("outputs", [])
        ],
    )
    print("DatasetEvent schema/consumer/lossless checks: passed")
    print("JobEvent schema/consumer/lossless checks: passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
