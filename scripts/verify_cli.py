#!/usr/bin/env python3
"""End-to-end checks for the MoonLineage command-line interface."""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import tempfile
import time
from contextlib import contextmanager
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def run_cli(
    moon: str,
    args: list[str],
    timeout: float | None = None,
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [moon, "run", "cmd/main", "--", *args],
        cwd=ROOT,
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
        timeout=timeout,
    )


def lock_shard_for_path(path: Path) -> str:
    parent = os.path.realpath(str(path.parent))
    identity = "".join(
        chr(ord(char) + 32) if "A" <= char <= "Z" else char
        for char in parent
    )
    value = 14695981039346656037
    encoded = identity.encode("utf-16-le")
    for offset in range(0, len(encoded), 2):
        unit = encoded[offset] | (encoded[offset + 1] << 8)
        value = ((value ^ unit) * 1099511628211) & 0xFFFFFFFFFFFFFFFF
    return format(value % 4096, "x")


@contextmanager
def hold_exclusive_lock(path: Path):
    """Hold a MoonBit-compatible exclusive advisory lock on one file."""
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor = os.open(
        path,
        os.O_RDWR | os.O_CREAT,
        0o600,
    )
    try:
        if os.name == "nt":
            import ctypes
            import msvcrt

            class Overlapped(ctypes.Structure):
                _fields_ = [
                    ("internal", ctypes.c_size_t),
                    ("internal_high", ctypes.c_size_t),
                    ("offset", ctypes.c_uint32),
                    ("offset_high", ctypes.c_uint32),
                    ("event", ctypes.c_void_p),
                ]

            overlapped = Overlapped()
            # MoonBit locks the last byte of the address space so advisory
            # locking does not collide with ordinary reads or writes.
            overlapped.offset = 0xFFFFFFFE
            overlapped.offset_high = 0xFFFFFFFF
            kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
            lock_file = kernel32.LockFileEx
            lock_file.argtypes = [
                ctypes.c_void_p,
                ctypes.c_uint32,
                ctypes.c_uint32,
                ctypes.c_uint32,
                ctypes.c_uint32,
                ctypes.POINTER(Overlapped),
            ]
            lock_file.restype = ctypes.c_int
            unlock_file = kernel32.UnlockFileEx
            unlock_file.argtypes = [
                ctypes.c_void_p,
                ctypes.c_uint32,
                ctypes.c_uint32,
                ctypes.c_uint32,
                ctypes.POINTER(Overlapped),
            ]
            unlock_file.restype = ctypes.c_int
            handle = msvcrt.get_osfhandle(descriptor)
            if not lock_file(
                handle,
                2,  # LOCKFILE_EXCLUSIVE_LOCK
                0,
                1,
                0,
                ctypes.byref(overlapped),
            ):
                raise OSError(ctypes.get_last_error(), "LockFileEx failed")
            try:
                yield
            finally:
                unlock_file(
                    handle,
                    0,
                    1,
                    0,
                    ctypes.byref(overlapped),
                )
        else:
            import fcntl

            fcntl.flock(descriptor, fcntl.LOCK_EX)
            try:
                yield
            finally:
                fcntl.flock(descriptor, fcntl.LOCK_UN)
    finally:
        os.close(descriptor)


def expect(condition: bool, message: str) -> None:
    if not condition:
        raise AssertionError(message)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon", help="path to the moon executable")
    args = parser.parse_args()

    root_manifest = (ROOT / "moon.mod").read_text(encoding="utf-8")
    expect(
        'supported_targets = [ "wasm", "wasm-gc", "js", "native" ]'
        in root_manifest,
        "root module target metadata must declare all four tested targets",
    )
    cli_manifest = (ROOT / "cmd" / "main" / "moon.pkg").read_text(
        encoding="utf-8"
    )
    expect(
        'supported_targets = "wasm + native"' in cli_manifest,
        "command package must declare its async filesystem target set",
    )

    demo = run_cli(args.moon, ["demo"])
    expect(demo.returncode == 0, f"demo failed:\n{demo.stdout}\n{demo.stderr}")
    expect("Graph: 3 events, 3 jobs, 4 datasets" in demo.stdout, "wrong demo counts")
    expect(
        'namespace="ml" · name="fraud-model-v3"' in demo.stdout,
        "demo impact is incomplete",
    )

    validate = run_cli(
        args.moon,
        ["validate", str(ROOT / "examples" / "orders.ndjson")],
    )
    expect(
        validate.returncode == 0,
        f"example validation failed:\n{validate.stdout}\n{validate.stderr}",
    )
    expect(
        "valid: 4 events, 4 run events, 3 jobs, 4 datasets" in validate.stdout,
        "wrong validation summary",
    )

    validate_json = run_cli(
        args.moon,
        ["validate-json", str(ROOT / "examples" / "orders.ndjson")],
    )
    expect(
        validate_json.returncode == 0,
        f"validate-json failed:\n{validate_json.stdout}\n{validate_json.stderr}",
    )
    expect(
        json.loads(validate_json.stdout)
        == {
            "schema": "moonlineage.validation-report.v1",
            "valid": True,
            "input_events": 4,
            "run_events": 4,
            "jobs": 3,
            "datasets": 4,
        },
        "validate-json report differs from expected summary",
    )

    with tempfile.TemporaryDirectory(prefix="moonlineage-duplicate-json-") as temp:
        first_order = (
            ROOT / "examples" / "orders.ndjson"
        ).read_text(encoding="utf-8").splitlines()[0]
        duplicate_path = Path(temp) / "duplicate.ndjson"
        duplicate_path.write_text(
            first_order + "\n" + first_order + "\n",
            encoding="utf-8",
        )
        duplicate_json = run_cli(
            args.moon,
            ["validate-json", str(duplicate_path)],
        )
        expect(
            duplicate_json.returncode == 0,
            f"duplicate validate-json failed:\n{duplicate_json.stderr}",
        )
        expect(
            json.loads(duplicate_json.stdout)
            == {
                "schema": "moonlineage.validation-report.v1",
                "valid": True,
                "input_events": 2,
                "run_events": 1,
                "jobs": 1,
                "datasets": 2,
            },
            "validate-json did not distinguish input lines from accepted run events",
        )

    impact = run_cli(
        args.moon,
        [
            "impact",
            str(ROOT / "examples" / "orders.ndjson"),
            "s3",
            "raw/orders",
        ],
    )
    expect(impact.returncode == 0, f"impact failed:\n{impact.stdout}\n{impact.stderr}")
    for name in (
        'namespace="s3" · name="curated/orders"',
        'namespace="warehouse" · name="ml/orders_features"',
        'namespace="ml" · name="fraud-model-v3"',
        'namespace="orders" · name="clean"',
        'namespace="ml" · name="build_features"',
        'namespace="ml" · name="train"',
    ):
        expect(name in impact.stdout, f"impact output missing {name}")

    impact_json = run_cli(
        args.moon,
        [
            "impact-json",
            str(ROOT / "examples" / "orders.ndjson"),
            "s3",
            "raw/orders",
        ],
    )
    expect(
        impact_json.returncode == 0,
        f"impact-json failed:\n{impact_json.stdout}\n{impact_json.stderr}",
    )
    impact_report = json.loads(impact_json.stdout)
    expect(
        impact_report
        == {
            "schema": "moonlineage.impact-report.v1",
            "direction": "downstream",
            "target": {"namespace": "s3", "name": "raw/orders"},
            "datasets": [
                {"namespace": "s3", "name": "curated/orders"},
                {"namespace": "warehouse", "name": "ml/orders_features"},
                {"namespace": "ml", "name": "fraud-model-v3"},
            ],
            "jobs": [
                {"namespace": "orders", "name": "clean"},
                {"namespace": "ml", "name": "build_features"},
                {"namespace": "ml", "name": "train"},
            ],
        },
        "impact-json report differs from structured oracle",
    )
    leaf_impact = run_cli(
        args.moon,
        [
            "impact-json",
            str(ROOT / "examples" / "orders.ndjson"),
            "ml",
            "fraud-model-v3",
        ],
    )
    expect(
        leaf_impact.returncode == 0
        and json.loads(leaf_impact.stdout)["datasets"] == []
        and json.loads(leaf_impact.stdout)["jobs"] == [],
        f"known leaf impact must return an empty successful report:\n"
        f"{leaf_impact.stdout}\n{leaf_impact.stderr}",
    )
    for query in ("impact", "impact-json", "upstream", "upstream-json"):
        missing_dataset = run_cli(
            args.moon,
            [
                query,
                str(ROOT / "examples" / "orders.ndjson"),
                "s3",
                "does-not-exist",
            ],
        )
        expect(
            missing_dataset.returncode == 2
            and missing_dataset.stdout == ""
            and "dataset not found" in missing_dataset.stderr,
            f"{query} must reject an unknown dataset target without partial "
            f"stdout: {missing_dataset.stderr}",
        )

    upstream = run_cli(
        args.moon,
        [
            "upstream",
            str(ROOT / "examples" / "orders.ndjson"),
            "ml",
            "fraud-model-v3",
        ],
    )
    expect(
        upstream.returncode == 0,
        f"upstream query failed:\n{upstream.stdout}\n{upstream.stderr}",
    )
    for name in (
        'namespace="warehouse" · name="ml/orders_features"',
        'namespace="s3" · name="curated/orders"',
        'namespace="s3" · name="raw/orders"',
        'namespace="orders" · name="clean"',
        'namespace="ml" · name="build_features"',
        'namespace="ml" · name="train"',
    ):
        expect(name in upstream.stdout, f"upstream output missing {name}")

    upstream_json = run_cli(
        args.moon,
        [
            "upstream-json",
            str(ROOT / "examples" / "orders.ndjson"),
            "ml",
            "fraud-model-v3",
        ],
    )
    expect(
        upstream_json.returncode == 0,
        f"upstream-json failed:\n{upstream_json.stdout}\n{upstream_json.stderr}",
    )
    upstream_report = json.loads(upstream_json.stdout)
    expect(
        upstream_report
        == {
            "schema": "moonlineage.impact-report.v1",
            "direction": "upstream",
            "target": {"namespace": "ml", "name": "fraud-model-v3"},
            "datasets": [
                {"namespace": "warehouse", "name": "ml/orders_features"},
                {"namespace": "s3", "name": "curated/orders"},
                {"namespace": "s3", "name": "raw/orders"},
            ],
            "jobs": [
                {"namespace": "orders", "name": "clean"},
                {"namespace": "ml", "name": "build_features"},
                {"namespace": "ml", "name": "train"},
            ],
        },
        "upstream-json report differs from structured oracle",
    )

    status = run_cli(
        args.moon,
        [
            "status",
            str(ROOT / "examples" / "orders.ndjson"),
            "orders",
            "clean",
        ],
    )
    expect(status.returncode == 0, f"status failed:\n{status.stdout}\n{status.stderr}")
    expect("Lifecycle: succeeded" in status.stdout, "wrong job lifecycle")
    expect("Active runs: 0" in status.stdout, "wrong active run count")

    status_json = run_cli(
        args.moon,
        [
            "status-json",
            str(ROOT / "examples" / "orders.ndjson"),
            "orders",
            "clean",
        ],
    )
    expect(
        status_json.returncode == 0,
        f"status-json failed:\n{status_json.stdout}\n{status_json.stderr}",
    )
    expect(
        json.loads(status_json.stdout)
        == {
            "schema": "moonlineage.job-status.v1",
            "job": {"namespace": "orders", "name": "clean"},
            "lifecycle": "succeeded",
            "active_runs": 0,
            "current_run_id": "11111111-1111-4111-8111-111111111111",
            "latest_event_type": "COMPLETE",
            "latest_event_time": "2026-12-03T08:05:00Z",
        },
        "status-json report differs from expected structured status",
    )
    with tempfile.TemporaryDirectory(prefix="moonlineage-uuid-case-") as uuid_temp:
        uuid_case_input = Path(uuid_temp) / "uuid-case.ndjson"
        uuid_case_lower = "abcdef01-2345-4678-8abc-0123456789ab"
        uuid_case_upper = "ABCDEF01-2345-4678-8ABC-0123456789AB"
        uuid_case_input.write_text(
            "\n".join(
                json.dumps(
                    {
                        "eventType": state,
                        "eventTime": event_time,
                        "producer": "https://example.com/producer",
                        "schemaURL": (
                            "https://openlineage.io/spec/2-0-2/"
                            "OpenLineage.json#/$defs/RunEvent"
                        ),
                        "run": {"runId": run_id},
                        "job": {"namespace": "compat", "name": "uuid-case"},
                        "inputs": [
                            {"namespace": "compat", "name": "source"}
                        ],
                        "outputs": [
                            {"namespace": "compat", "name": "output"}
                        ],
                    },
                    separators=(",", ":"),
                )
                for state, event_time, run_id in (
                    ("START", "2026-12-20T10:00:00Z", uuid_case_lower),
                    ("START", "2026-12-20T10:00:00Z", uuid_case_upper),
                    ("COMPLETE", "2026-12-20T10:01:00Z", uuid_case_upper),
                )
            )
            + "\n",
            encoding="utf-8",
        )
        uuid_case_status = run_cli(
            args.moon,
            ["status-json", str(uuid_case_input), "compat", "uuid-case"],
        )
        uuid_case_report = (
            json.loads(uuid_case_status.stdout)
            if uuid_case_status.returncode == 0
            else None
        )
        expect(
            uuid_case_report
            == {
                "schema": "moonlineage.job-status.v1",
                "job": {"namespace": "compat", "name": "uuid-case"},
                "lifecycle": "succeeded",
                "active_runs": 0,
                "current_run_id": uuid_case_lower,
                "latest_event_type": "COMPLETE",
                "latest_event_time": "2026-12-20T10:01:00Z",
            },
            "UUID case variants must share one run identity while retaining "
            f"the first observed spelling: {uuid_case_status.stdout}\n"
            f"{uuid_case_status.stderr}",
        )
        uuid_case_validation = run_cli(
            args.moon,
            ["validate-json", str(uuid_case_input)],
        )
        expect(
            uuid_case_validation.returncode == 0
            and json.loads(uuid_case_validation.stdout)
            == {
                "schema": "moonlineage.validation-report.v1",
                "valid": True,
                "input_events": 3,
                "run_events": 2,
                "jobs": 1,
                "datasets": 2,
            },
            "UUID case variants of the same RunEvent must deduplicate while "
            "START and COMPLETE remain distinct: "
            f"{uuid_case_validation.stdout}\n{uuid_case_validation.stderr}",
        )

    with tempfile.TemporaryDirectory(prefix="moonlineage-cross-job-uuid-") as owner_temp:
        owner_input = Path(owner_temp) / "cross-job.ndjson"
        owner_lower = "abcdef01-2345-4678-8abc-0123456789ab"
        owner_upper = owner_lower.upper()
        same_run = {
            "eventTime": "2026-12-20T10:00:00Z",
            "producer": "https://example.com/producer",
            "schemaURL": (
                "https://openlineage.io/spec/2-0-2/"
                "OpenLineage.json#/$defs/RunEvent"
            ),
        }
        owner_events = [
            {
                **same_run,
                "eventType": "START",
                "run": {"runId": owner_lower},
                "job": {"namespace": "compat", "name": "owner-a"},
            },
            {
                **same_run,
                "eventType": "COMPLETE",
                "run": {"runId": owner_upper},
                "job": {"namespace": "compat", "name": "owner-b"},
            },
        ]
        owner_input.write_text(
            "".join(
                json.dumps(event, separators=(",", ":")) + "\n"
                for event in owner_events
            ),
            encoding="utf-8",
        )
        for command in ("validate", "validate-json"):
            conflict_result = run_cli(args.moon, [command, str(owner_input)])
            expect(
                conflict_result.returncode == 2
                and conflict_result.stdout == ""
                and "already associated with another job" in conflict_result.stderr,
                f"{command} must reject a globally reused Run UUID: "
                f"{conflict_result.stdout}\n{conflict_result.stderr}",
            )
        conflict_snapshot = Path(owner_temp) / "conflict.snapshot.json"
        conflict_snapshot_result = run_cli(
            args.moon,
            ["snapshot", str(owner_input), str(conflict_snapshot)],
        )
        expect(
            conflict_snapshot_result.returncode == 2
            and not conflict_snapshot.exists(),
            "snapshot creation must reject conflicting Run UUID owners: "
            f"{conflict_snapshot_result.stdout}\n{conflict_snapshot_result.stderr}",
        )
        conflict_snapshot.write_text(
            json.dumps(
                {
                    "schema": "moonlineage.snapshot.v1",
                    "openlineageSpecVersion": "2.0.2",
                    "events": owner_events,
                },
                separators=(",", ":"),
            ),
            encoding="utf-8",
        )
        replay_conflict = run_cli(
            args.moon,
            ["replay", str(conflict_snapshot)],
        )
        expect(
            replay_conflict.returncode == 2
            and "$.events[1]" in replay_conflict.stderr
            and "already associated with another job" in replay_conflict.stderr,
            "snapshot replay must report the conflicting event index: "
            f"{replay_conflict.stdout}\n{replay_conflict.stderr}",
        )

    with tempfile.TemporaryDirectory(prefix="moonlineage-facet-uuid-") as facet_temp:
        facet_root = Path(facet_temp)
        producer = "https://example.com/producer"
        run_schema = (
            "https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent"
        )
        job_schema = (
            "https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent"
        )

        def run_event_fixture(
            run_id: str,
            job_name: str,
            facet_name: str,
            facet: dict[str, object],
        ) -> dict[str, object]:
            return {
                "eventType": "COMPLETE",
                "eventTime": "2026-12-25T15:05:00Z",
                "producer": producer,
                "schemaURL": run_schema,
                "run": {
                    "runId": run_id,
                    "facets": {facet_name: facet},
                },
                "job": {"namespace": "facet-check", "name": job_name},
            }

        def parent_facet(parent_id: str, root_id: str) -> dict[str, object]:
            return {
                "_producer": producer,
                "_schemaURL": (
                    "https://openlineage.io/spec/facets/1-2-0/"
                    "ParentRunFacet.json#/$defs/ParentRunFacet"
                ),
                "run": {"runId": parent_id},
                "job": {"namespace": "parent", "name": "job"},
                "root": {
                    "run": {"runId": root_id},
                    "job": {"namespace": "root", "name": "job"},
                },
            }

        def dependencies_facet(upstream_id: str) -> dict[str, object]:
            return {
                "_producer": producer,
                "_schemaURL": (
                    "https://openlineage.io/spec/facets/1-0-1/"
                    "JobDependenciesRunFacet.json#/$defs/"
                    "JobDependenciesRunFacet"
                ),
                "upstream": [
                    {
                        "job": {"namespace": "up", "name": "job"},
                        "run": {"runId": upstream_id},
                    }
                ],
            }

        def job_event_fixture(entry_id: str, input_id: str) -> dict[str, object]:
            return {
                "eventTime": "2026-12-25T15:05:00Z",
                "producer": producer,
                "schemaURL": job_schema,
                "job": {
                    "namespace": "facet-check",
                    "name": "lineage-job",
                    "facets": {
                        "lineage": {
                            "_producer": producer,
                            "_schemaURL": (
                                "https://openlineage.io/spec/facets/1-0-0/"
                                "LineageFacet.json#/$defs/LineageJobFacet"
                            ),
                            "entries": [
                                {
                                    "type": "JOB",
                                    "runId": entry_id,
                                    "inputs": [
                                        {"type": "JOB", "runId": input_id}
                                    ],
                                }
                            ],
                        }
                    },
                },
            }

        parent_upper = "4AAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA"
        root_upper = "4BBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB"
        upstream_upper = "4CCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC"
        entry_upper = "4DDDDDDD-DDDD-4DDD-8DDD-DDDDDDDDDDDD"
        lineage_input_upper = "4EEEEEEE-EEEE-4EEE-8EEE-EEEEEEEEEEEE"
        custom_upper = "4FFFFFFF-FFFF-4FFF-8FFF-FFFFFFFFFFFF"
        custom_facet_upper = {
            "_producer": producer,
            "_schemaURL": "https://example.com/facets/CustomFacet.json",
            "runId": custom_upper,
        }
        custom_facet_lower = {
            **custom_facet_upper,
            "runId": custom_upper.lower(),
        }
        facet_events = [
            run_event_fixture(
                "41111111-1111-4111-8111-111111111111",
                "parent-facet",
                "parent",
                parent_facet(parent_upper, root_upper),
            ),
            run_event_fixture(
                "41111111-1111-4111-8111-111111111111",
                "parent-facet",
                "parent",
                parent_facet(parent_upper.lower(), root_upper.lower()),
            ),
            run_event_fixture(
                "42222222-2222-4222-8222-222222222222",
                "dependencies-facet",
                "jobDependencies",
                dependencies_facet(upstream_upper),
            ),
            run_event_fixture(
                "42222222-2222-4222-8222-222222222222",
                "dependencies-facet",
                "jobDependencies",
                dependencies_facet(upstream_upper.lower()),
            ),
            job_event_fixture(entry_upper, lineage_input_upper),
            job_event_fixture(entry_upper.lower(), lineage_input_upper.lower()),
            run_event_fixture(
                "43333333-3333-4333-8333-333333333333",
                "custom-facet",
                "custom",
                custom_facet_upper,
            ),
            run_event_fixture(
                "43333333-3333-4333-8333-333333333333",
                "custom-facet",
                "custom",
                custom_facet_lower,
            ),
        ]
        facet_input = facet_root / "facet-uuid.ndjson"
        facet_input.write_text(
            "\n".join(
                json.dumps(event, separators=(",", ":"))
                for event in facet_events
            )
            + "\n",
            encoding="utf-8",
        )
        facet_validation = run_cli(
            args.moon,
            ["validate-json", str(facet_input)],
        )
        expect(
            facet_validation.returncode == 0
            and json.loads(facet_validation.stdout)
            == {
                "schema": "moonlineage.validation-report.v1",
                "valid": True,
                "input_events": 8,
                "run_events": 4,
                "jobs": 4,
                "datasets": 0,
            },
            "standard facet UUID references must canonicalize while custom "
            "facet payloads remain case-sensitive: "
            f"{facet_validation.stdout}\n{facet_validation.stderr}",
        )
        facet_snapshot = facet_root / "facet-uuid.snapshot.json"
        facet_snapshot_result = run_cli(
            args.moon,
            ["snapshot", str(facet_input), str(facet_snapshot)],
        )
        expect(
            facet_snapshot_result.returncode == 0
            and facet_snapshot_result.stdout.strip()
            == "snapshot: 5 OpenLineage events",
            "standard facet UUID duplicates must collapse across all event "
            "families in snapshots: "
            f"{facet_snapshot_result.stdout}\n{facet_snapshot_result.stderr}",
        )

    help_result = run_cli(args.moon, ["help"])
    expect(help_result.returncode == 0, "help must exit successfully")
    expect("MoonLineage" in help_result.stdout, "help output is missing")
    expect(
        "RunEvent, DatasetEvent, or JobEvent" in help_result.stdout,
        "help output must document all three event families",
    )

    compatible = run_cli(
        args.moon,
        [
            "schema-check",
            str(ROOT / "compat" / "schema-before.json"),
            str(ROOT / "compat" / "schema-compatible-after.json"),
        ],
    )
    expect(
        compatible.returncode == 0,
        f"compatible schema policy failed:\n{compatible.stdout}\n{compatible.stderr}",
    )
    compatible_report = json.loads(compatible.stdout)
    expect(
        compatible_report["schema"] == "moonlineage.schema-compatibility.v1",
        "wrong schema policy report version",
    )
    expect(compatible_report["compatible"] is True, "warning must remain compatible")
    expect(compatible_report["severity"] == "warning", "wrong compatible severity")
    compatible_kinds = {change["kind"] for change in compatible_report["changes"]}
    expect(
        compatible_kinds == {"added", "nullability_changed"},
        "compatible schema changes are incomplete",
    )

    breaking = run_cli(
        args.moon,
        [
            "schema-check",
            str(ROOT / "compat" / "schema-before.json"),
            str(ROOT / "compat" / "schema-breaking-after.json"),
        ],
    )
    expect(
        breaking.returncode == 3,
        f"breaking schema policy must exit with status 3:\n"
        f"{breaking.stdout}\n{breaking.stderr}",
    )
    breaking_report = json.loads(breaking.stdout)
    expect(breaking_report["compatible"] is False, "breaking report marked compatible")
    expect(breaking_report["severity"] == "breaking", "wrong breaking severity")
    breaking_kinds = {change["kind"] for change in breaking_report["changes"]}
    expect(
        breaking_kinds == {"removed", "type_changed"},
        "breaking schema changes are incomplete",
    )

    nested_schema = run_cli(
        args.moon,
        [
            "schema-check",
            str(ROOT / "compat" / "schema-nested-before.json"),
            str(ROOT / "compat" / "schema-nested-after.json"),
        ],
    )
    expect(
        nested_schema.returncode == 3,
        f"nested breaking schema policy must exit with status 3:\n"
        f"{nested_schema.stdout}\n{nested_schema.stderr}",
    )
    nested_report = json.loads(nested_schema.stdout)
    nested_changes = {
        (change["kind"], change["field"]): change
        for change in nested_report["changes"]
    }
    expect(
        nested_changes[("type_changed", "address.zip")]["before_type"] == "STRING"
        and nested_changes[("type_changed", "address.zip")]["after_type"] == "LONG",
        "nested type change was not reported with its dotted path",
    )
    expect(
        ("added", "address.geo.lng") in nested_changes
        and ("added", "address.country") in nested_changes,
        "nested additions are missing from CLI report",
    )

    column_lineage = run_cli(
        args.moon,
        [
            "column-lineage",
            str(ROOT / "examples" / "column-lineage.sql"),
        ],
    )
    expect(
        column_lineage.returncode == 0,
        f"column lineage failed:\n{column_lineage.stdout}\n{column_lineage.stderr}",
    )
    column_report = json.loads(column_lineage.stdout)
    expect(
        column_report["schema"] == "moonlineage.column-lineage.v1",
        "wrong column lineage report version",
    )
    expect(
        column_report["source_tables"] == ["raw_orders", "customers"],
        "wrong column lineage source tables",
    )
    expect(
        [output["output"] for output in column_report["outputs"]]
        == ["order_id", "amount", "customer_segment"],
        "wrong column lineage outputs",
    )

    unknown = run_cli(args.moon, ["unknown-command"])
    expect(unknown.returncode == 2, "unknown command must exit with status 2")
    for command in ("demo", "help", "--help", "-h"):
        extra = run_cli(args.moon, [command, "unexpected"])
        expect(
            extra.returncode == 2
            and "MoonLineage" in extra.stdout
            and "MoonLineage demo" not in extra.stdout,
            f"{command} must reject unexpected trailing arguments: "
            f"{extra.stdout}\n{extra.stderr}",
        )

    with tempfile.TemporaryDirectory(prefix="moonlineage-cli-") as temp:
        temp_root = Path(temp)
        malformed_events = {
            "empty-object": "{}",
            "truncated": '{"eventType":"COMPLETE"',
            "duplicate-key": '{"eventType":"START","eventType":"COMPLETE"}',
            "invalid-date": (
                '{"eventType":"COMPLETE","eventTime":"2026-02-31T10:00:00Z",'
                '"producer":"https://example.com","schemaURL":'
                '"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent",'
                '"run":{"runId":"11111111-1111-4111-8111-111111111111"},'
                '"job":{"namespace":"x","name":"y"}}'
            ),
            "invalid-uuid": (
                '{"eventType":"COMPLETE","eventTime":"2026-12-11T10:00:00Z",'
                '"producer":"https://example.com","schemaURL":'
                '"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent",'
                '"run":{"runId":"bad"},"job":{"namespace":"x","name":"y"}}'
            ),
            "wrong-schema": (
                '{"eventType":"COMPLETE","eventTime":"2026-12-11T10:00:00Z",'
                '"producer":"https://example.com","schemaURL":'
                '"https://example.com/schema","run":{"runId":'
                '"11111111-1111-4111-8111-111111111111"},'
                '"job":{"namespace":"x","name":"y"}}'
            ),
            "array-root": "[]",
            "string-root": '"event"',
            "null-root": "null",
            "bad-inputs": (
                '{"eventType":"COMPLETE","eventTime":"2026-12-11T10:00:00Z",'
                '"producer":"https://example.com","schemaURL":'
                '"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent",'
                '"run":{"runId":"11111111-1111-4111-8111-111111111111"},'
                '"job":{"namespace":"x","name":"y"},"inputs":{}}'
            ),
            "unknown-event": (
                '{"eventType":"UNKNOWN","eventTime":"2026-12-11T10:00:00Z",'
                '"producer":"https://example.com","schemaURL":'
                '"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent",'
                '"run":{"runId":"11111111-1111-4111-8111-111111111111"},'
                '"job":{"namespace":"x","name":"y"}}'
            ),
            "mixed-family": (
                '{"eventTime":"2026-12-11T10:00:00Z",'
                '"producer":"https://example.com","schemaURL":'
                '"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent",'
                '"job":{"namespace":"x","name":"y"},'
                '"dataset":{"namespace":"x","name":"z"}}'
            ),
        }
        for name, payload in malformed_events.items():
            malformed_path = temp_root / f"{name}.json"
            malformed_path.write_text(payload, encoding="utf-8")
            malformed_result = run_cli(args.moon, ["validate", str(malformed_path)])
            expect(
                malformed_result.returncode == 2,
                f"malformed case {name} must exit with status 2",
            )

        invalid_utf8 = temp_root / "invalid-utf8.ndjson"
        invalid_utf8.write_bytes(
            (
                '{"eventType":"COMPLETE","eventTime":"2026-12-21T10:00:00Z",'
                '"producer":"https://example.com/producer","schemaURL":'
                '"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent",'
                '"run":{"runId":"11111111-1111-4111-8111-111111111111"},'
                '"job":{"namespace":"matrix","name":"utf8"},"x":"'
            ).encode("utf-8")
            + b"\xff\"}\n"
        )
        invalid_utf8_result = run_cli(args.moon, ["validate", str(invalid_utf8)])
        expect(
            invalid_utf8_result.returncode == 2
            and invalid_utf8_result.stdout == ""
            and "MalformedText" in invalid_utf8_result.stderr,
            "invalid UTF-8 in an otherwise valid event must fail explicitly: "
            f"{invalid_utf8_result.stderr}",
        )
        consumer_compatible = run_cli(
            args.moon,
            [
                "validate",
                "--consumer-compatible",
                str(ROOT / "examples" / "orders.ndjson"),
            ],
        )
        expect(
            consumer_compatible.returncode == 0
            and "valid: 4 events, 4 run events, 3 jobs, 4 datasets"
            in consumer_compatible.stdout,
            "consumer-compatible validation rejected ordinary events: "
            f"{consumer_compatible.stderr}",
        )
        consumer_compatible_json = run_cli(
            args.moon,
            [
                "validate-json",
                "--consumer-compatible",
                str(ROOT / "examples" / "orders.ndjson"),
            ],
        )
        expect(
            consumer_compatible_json.returncode == 0
            and json.loads(consumer_compatible_json.stdout)["valid"] is True,
            "consumer-compatible validate-json rejected ordinary events: "
            f"{consumer_compatible_json.stderr}",
        )
        for name, event_time, diagnostic in (
            (
                "leap-second",
                "2016-12-31T23:59:60Z",
                "leap second :60",
            ),
            (
                "year-zero",
                "0000-02-29T10:00:00Z",
                "year 0000",
            ),
        ):
            compatibility_event = temp_root / f"{name}.ndjson"
            compatibility_event.write_text(
                json.dumps(
                    {
                        "eventType": "COMPLETE",
                        "eventTime": event_time,
                        "producer": "https://example.com/producer",
                        "schemaURL": (
                            "https://openlineage.io/spec/2-0-2/"
                            "OpenLineage.json#/$defs/RunEvent"
                        ),
                        "run": {
                            "runId": "12121212-1212-4212-8212-121212121212"
                        },
                        "job": {
                            "namespace": "compat",
                            "name": name,
                        },
                    },
                    separators=(",", ":"),
                )
                + "\n",
                encoding="utf-8",
            )
            standards_result = run_cli(
                args.moon,
                ["validate", str(compatibility_event)],
            )
            expect(
                standards_result.returncode == 0,
                f"standard RFC 3339 {name} validation failed: "
                f"{standards_result.stderr}",
            )
            python_result = run_cli(
                args.moon,
                [
                    "validate",
                    "--consumer-compatible",
                    str(compatibility_event),
                ],
            )
            expect(
                python_result.returncode == 2
                and python_result.stdout == ""
                and "openlineage-python 1.55.0" in python_result.stderr
                and diagnostic in python_result.stderr,
                f"consumer-compatible validation must reject {name}: "
                f"{python_result.stderr}",
            )
        illegal_leap_event = temp_root / "illegal-leap-second.ndjson"
        illegal_leap_event.write_text(
            json.dumps(
                {
                    "eventType": "COMPLETE",
                    "eventTime": "2026-12-01T12:34:60Z",
                    "producer": "https://example.com/producer",
                    "schemaURL": (
                        "https://openlineage.io/spec/2-0-2/"
                        "OpenLineage.json#/$defs/RunEvent"
                    ),
                    "run": {
                        "runId": "13131313-1313-4313-8313-131313131313"
                    },
                    "job": {
                        "namespace": "compat",
                        "name": "illegal-leap",
                    },
                },
                separators=(",", ":"),
            )
            + "\n",
            encoding="utf-8",
        )
        for illegal_command in ("validate", "validate-json"):
            illegal_leap_result = run_cli(
                args.moon,
                [illegal_command, str(illegal_leap_event)],
            )
            expect(
                illegal_leap_result.returncode == 2
                and illegal_leap_result.stdout == ""
                and "expected RFC 3339 date-time"
                in illegal_leap_result.stderr,
                f"{illegal_command} accepted a non-leap second 60: "
                f"{illegal_leap_result.stdout}\n{illegal_leap_result.stderr}",
            )

        empty_input = temp_root / "empty.ndjson"
        empty_input.write_text("\n  \n\n", encoding="utf-8")
        empty_result = run_cli(args.moon, ["validate", str(empty_input)])
        expect(
            empty_result.returncode == 2,
            "empty event input must exit with status 2",
        )
        expect(
            "no OpenLineage events" in empty_result.stderr,
            "empty event diagnostic is missing",
        )

        oversized = temp_root / "oversized.ndjson"
        with oversized.open("wb") as stream:
            stream.seek(67_108_865)
            stream.write(b"\n")
        oversized_result = run_cli(args.moon, ["validate", str(oversized)])
        expect(
            oversized_result.returncode == 2,
            "oversized input must exit with status 2",
        )
        expect(
            "67108864-byte limit" in oversized_result.stderr,
            "oversized input diagnostic is missing",
        )

        oversized_snapshot = temp_root / "oversized.snapshot.json"
        with oversized_snapshot.open("wb") as stream:
            stream.seek(67_174_401)
            stream.write(b"\n")
        oversized_snapshot_result = run_cli(
            args.moon,
            ["replay", str(oversized_snapshot)],
        )
        expect(
            oversized_snapshot_result.returncode == 2
            and oversized_snapshot_result.stdout == ""
            and "67174400-byte limit" in oversized_snapshot_result.stderr,
            "oversized snapshot must fail cleanly before reading",
        )

        unsupported_sql = temp_root / "unsupported.sql"
        unsupported_sql.write_text(
            "WITH recent AS (SELECT id FROM orders) SELECT id FROM recent",
            encoding="utf-8",
        )
        unsupported_result = run_cli(
            args.moon,
            ["column-lineage", str(unsupported_sql)],
        )
        expect(
            unsupported_result.returncode == 2,
            "unsupported SQL must exit with status 2",
        )
        expect(
            "WITH/CTE" in unsupported_result.stderr,
            "unsupported SQL diagnostic is missing",
        )

        mismatched_dataset = temp_root / "mismatched-dataset.json"
        dataset_payload = json.loads(
            (ROOT / "compat" / "schema-before.json").read_text(encoding="utf-8")
        )
        dataset_payload["name"] = "curated/other_orders"
        mismatched_dataset.write_text(
            json.dumps(dataset_payload),
            encoding="utf-8",
        )
        mismatch_result = run_cli(
            args.moon,
            [
                "schema-check",
                str(ROOT / "compat" / "schema-before.json"),
                str(mismatched_dataset),
            ],
        )
        expect(
            mismatch_result.returncode == 2,
            "different dataset identities must exit with status 2",
        )
        expect(
            "schema datasets differ" in mismatch_result.stderr,
            "mismatched dataset diagnostic is missing",
        )

        duplicate_schema = temp_root / "duplicate-schema.json"
        duplicate_schema.write_text(
            json.dumps(
                {
                    "fields": [
                        {"name": "id", "type": "LONG"},
                        {"name": "id", "type": "STRING"},
                    ]
                }
            ),
            encoding="utf-8",
        )
        duplicate_result = run_cli(
            args.moon,
            [
                "schema-check",
                str(duplicate_schema),
                str(ROOT / "compat" / "schema-before.json"),
            ],
        )
        expect(
            duplicate_result.returncode == 2,
            "duplicate schema fields must exit with status 2",
        )
        expect(
            "duplicate" in duplicate_result.stderr,
            "duplicate schema diagnostic is missing",
        )

        invalid = temp_root / "invalid.ndjson"
        invalid.write_text(
            json.dumps(
                {
                    "eventType": "COMPLETE",
                    "eventTime": "2026-12-08T10:00:00Z",
                    "producer": "https://example.com/producer",
                    "run": {"runId": "11111111-1111-4111-8111-111111111111"},
                    "job": {"namespace": "jobs", "name": "invalid"},
                }
            )
            + "\n",
            encoding="utf-8",
        )
        invalid_result = run_cli(args.moon, ["validate", str(invalid)])
        expect(invalid_result.returncode == 2, "invalid event must exit with status 2")
        expect(
            "schemaURL" in invalid_result.stderr,
            "invalid event error must identify schemaURL",
        )
        invalid_validate_json = run_cli(
            args.moon,
            ["validate-json", str(invalid)],
        )
        expect(
            invalid_validate_json.returncode == 2
            and invalid_validate_json.stdout == "",
            "invalid validate-json input must fail without partial stdout",
        )
        invalid_impact_json = run_cli(
            args.moon,
            ["impact-json", str(invalid), "jobs", "invalid"],
        )
        expect(
            invalid_impact_json.returncode == 2
            and invalid_impact_json.stdout == "",
            "invalid JSON impact query must fail without partial stdout",
        )

        output = temp_root / "roundtrip.json"
        roundtrip = run_cli(
            args.moon,
            [
                "roundtrip",
                str(ROOT / "compat" / "run-event.json"),
                str(output),
            ],
        )
        expect(
            roundtrip.returncode == 0,
            f"roundtrip failed:\n{roundtrip.stdout}\n{roundtrip.stderr}",
        )
        original = json.loads(
            (ROOT / "compat" / "run-event.json").read_text(encoding="utf-8")
        )
        returned = json.loads(output.read_text(encoding="utf-8"))
        expect(original == returned, "CLI roundtrip changed JSON data")
        expect(
            list(temp_root.glob(".moonlineage-tmp-*")) == [],
            "roundtrip left a temporary output file",
        )
        os.chmod(output, 0o444)
        try:
            readonly_roundtrip = run_cli(
                args.moon,
                [
                    "roundtrip",
                    str(ROOT / "compat" / "run-event.json"),
                    str(output),
                ],
            )
        finally:
            os.chmod(output, 0o666)
        expect(
            readonly_roundtrip.returncode == 0
            and json.loads(output.read_text(encoding="utf-8")) == original
            and list(temp_root.glob(".moonlineage-tmp-*")) == [],
            "read-only CLI output replacement failed or left staging files: "
            f"{readonly_roundtrip.stdout}\n{readonly_roundtrip.stderr}",
        )

        mixed_input = temp_root / "mixed.ndjson"
        mixed_output = temp_root / "mixed.roundtrip.ndjson"
        fixtures = [
            json.loads(
                (ROOT / "compat" / fixture).read_text(encoding="utf-8")
            )
            for fixture in (
                "run-event.json",
                "dataset-event.json",
                "job-event.json",
            )
        ]
        mixed_input.write_text(
            "".join(
                json.dumps(item, separators=(",", ":")) + "\n"
                for item in fixtures
            ),
            encoding="utf-8",
        )
        mixed_roundtrip = run_cli(
            args.moon,
            ["roundtrip", str(mixed_input), str(mixed_output)],
        )
        expect(
            mixed_roundtrip.returncode == 0,
            f"mixed roundtrip failed:\n{mixed_roundtrip.stdout}\n"
            f"{mixed_roundtrip.stderr}",
        )
        returned_mixed = [
            json.loads(line)
            for line in mixed_output.read_text(encoding="utf-8").splitlines()
            if line.strip()
        ]
        expect(
            returned_mixed == fixtures,
            "mixed-family roundtrip changed event content or order",
        )

        report_html = temp_root / "impact-report.html"
        report_result = run_cli(
            args.moon,
            [
                "report",
                str(ROOT / "examples" / "orders.ndjson"),
                str(report_html),
                "s3",
                "raw/orders",
            ],
        )
        expect(
            report_result.returncode == 0
            and "report: 3 downstream datasets, 3 affected jobs"
            in report_result.stdout,
            f"HTML impact report failed:\n"
            f"{report_result.stdout}\n{report_result.stderr}",
        )
        report_text = report_html.read_text(encoding="utf-8")
        expect(
            report_text.startswith("<!doctype html>")
            and "Content-Security-Policy" in report_text
            and '<svg class="graph"' in report_text
            and "namespace=&quot;s3&quot; · name=&quot;raw/orders&quot;"
            in report_text
            and "namespace=&quot;orders&quot; · name=&quot;clean&quot;"
            in report_text
            and "namespace=&quot;ml&quot; · name=&quot;fraud-model-v3&quot;"
            in report_text
            and "external network" in report_text,
            "HTML impact report is missing graph or impact evidence",
        )
        expect(
            report_html.read_bytes()
            == (ROOT / "examples" / "orders-impact-report.html").read_bytes(),
            "checked-in sample impact report drifted from report output",
        )
        report_race_processes = [
            subprocess.Popen(
                [
                    args.moon,
                    "run",
                    "cmd/main",
                    "--",
                    "report",
                    str(ROOT / "examples" / "orders.ndjson"),
                    str(report_html),
                    "s3",
                    "raw/orders",
                ],
                cwd=ROOT,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                encoding="utf-8",
            )
            for _ in range(6)
        ]
        report_race_results = [
            process.communicate(timeout=120)
            for process in report_race_processes
        ]
        expect(
            all(process.returncode == 0 for process in report_race_processes)
            and report_html.read_bytes()
            == (ROOT / "examples" / "orders-impact-report.html").read_bytes(),
            "concurrent report writers must leave one complete deterministic "
            f"report: {[(p.returncode, r) for p, r in zip(report_race_processes, report_race_results)]}",
        )
        hostile_report_input = temp_root / "hostile-report.ndjson"
        hostile_focus = 'src<&"'
        hostile_report_input.write_text(
            json.dumps(
                {
                    "eventType": "COMPLETE",
                    "eventTime": "2026-12-24T22:00:00Z",
                    "producer": "https://example.com/producer",
                    "schemaURL": (
                        "https://openlineage.io/spec/2-0-2/"
                        "OpenLineage.json#/$defs/RunEvent"
                    ),
                    "run": {
                        "runId": "78787878-7878-4787-8787-878787878787"
                    },
                    "job": {
                        "namespace": "hostile",
                        "name": "<script>alert(1)</script>&\u202e",
                    },
                    "inputs": [
                        {"namespace": "hostile", "name": hostile_focus}
                    ],
                    "outputs": [
                        {
                            "namespace": "hostile",
                            "name": "dst\n&<",
                        }
                    ],
                },
                separators=(",", ":"),
            )
            + "\n",
            encoding="utf-8",
        )
        hostile_report = temp_root / "hostile-report.html"
        hostile_result = run_cli(
            args.moon,
            [
                "report",
                str(hostile_report_input),
                str(hostile_report),
                "hostile",
                hostile_focus,
            ],
        )
        hostile_html = (
            hostile_report.read_text(encoding="utf-8")
            if hostile_report.exists()
            else ""
        )
        expect(
            hostile_result.returncode == 0
            and "<script>" not in hostile_html
            and "&lt;script&gt;alert(1)&lt;/script&gt;&amp;"
            in hostile_html
            and r"dst\u{000a}&amp;&lt;" in hostile_html
            and "\\u{202e}" in hostile_html
            and "\u202e" not in hostile_html,
            "HTML report did not escape hostile lineage names: "
            f"{hostile_result.stderr}",
        )
        ambiguous_report_input = temp_root / "ambiguous-report.ndjson"
        ambiguous_report_input.write_text(
            json.dumps(
                {
                    "eventType": "COMPLETE",
                    "eventTime": "2026-12-24T22:00:00Z",
                    "producer": "https://example.com/producer",
                    "schemaURL": (
                        "https://openlineage.io/spec/2-0-2/"
                        "OpenLineage.json#/$defs/RunEvent"
                    ),
                    "run": {
                        "runId": "89898989-8989-4989-8989-898989898989"
                    },
                    "job": {
                        "namespace": "compat",
                        "name": "fanout",
                    },
                    "inputs": [
                        {"namespace": "compat", "name": "source"}
                    ],
                    "outputs": [
                        {"namespace": "a/b", "name": "c"},
                        {"namespace": "a", "name": "b/c"},
                        {"namespace": "a · name=b", "name": "c"},
                        {"namespace": "a", "name": "b · name=c"},
                    ],
                },
                separators=(",", ":"),
            )
            + "\n",
            encoding="utf-8",
        )
        ambiguous_report = temp_root / "ambiguous-report.html"
        ambiguous_result = run_cli(
            args.moon,
            [
                "report",
                str(ambiguous_report_input),
                str(ambiguous_report),
                "compat",
                "source",
            ],
        )
        ambiguous_html = (
            ambiguous_report.read_text(encoding="utf-8")
            if ambiguous_report.exists()
            else ""
        )
        expect(
            ambiguous_result.returncode == 0
            and '>namespace=&quot;a/b&quot; · name=&quot;c&quot;</text>'
            in ambiguous_html
            and '>namespace=&quot;a&quot; · name=&quot;b/c&quot;</text>'
            in ambiguous_html
            and (
                "<title>namespace=&quot;a/b&quot; · name=&quot;c&quot;</title>"
                in ambiguous_html
            )
            and (
                "<title>namespace=&quot;a&quot; · name=&quot;b/c&quot;</title>"
                in ambiguous_html
            )
            and (
                "<title>namespace=&quot;a · name=b&quot; · "
                "name=&quot;c&quot;</title>"
                in ambiguous_html
            )
            and (
                "<title>namespace=&quot;a&quot; · "
                "name=&quot;b · name=c&quot;</title>"
                in ambiguous_html
            )
            and "<title>a/b/c</title>" not in ambiguous_html,
            "HTML report must keep namespace and name visibly and "
            "structurally distinct: "
            f"{ambiguous_result.stdout}\n{ambiguous_result.stderr}",
        )
        ambiguous_text_result = run_cli(
            args.moon,
            [
                "impact",
                str(ambiguous_report_input),
                "compat",
                "source",
            ],
        )
        expect(
            ambiguous_text_result.returncode == 0
            and '  - namespace="a/b" · name="c"\n'
            in ambiguous_text_result.stdout
            and '  - namespace="a" · name="b/c"\n'
            in ambiguous_text_result.stdout
            and '  - namespace="a · name=b" · name="c"\n'
            in ambiguous_text_result.stdout
            and '  - namespace="a" · name="b · name=c"\n'
            in ambiguous_text_result.stdout,
            "plain CLI impact output must keep namespace and name distinct: "
            f"{ambiguous_text_result.stdout}\n{ambiguous_text_result.stderr}",
        )
        ambiguous_jobs_input = temp_root / "ambiguous-jobs.ndjson"
        ambiguous_jobs_input.write_text(
            "\n".join(
                json.dumps(
                    {
                        "eventType": "COMPLETE",
                        "eventTime": event_time,
                        "producer": "https://example.com/producer",
                        "schemaURL": (
                            "https://openlineage.io/spec/2-0-2/"
                            "OpenLineage.json#/$defs/RunEvent"
                        ),
                        "run": {"runId": run_id},
                        "job": {"namespace": job_ns, "name": job_name},
                        "inputs": [
                            {"namespace": "compat", "name": input_name}
                        ],
                        "outputs": [
                            {"namespace": "compat", "name": output_name}
                        ],
                    },
                    separators=(",", ":"),
                )
                for (
                    event_time,
                    run_id,
                    job_ns,
                    job_name,
                    input_name,
                    output_name,
                ) in (
                    (
                        "2026-12-24T22:00:00Z",
                        "91919191-9191-4191-8191-919191919191",
                        "a/b",
                        "c",
                        "source",
                        "hop",
                    ),
                    (
                        "2026-12-24T22:01:00Z",
                        "92929292-9292-4292-8292-929292929292",
                        "a",
                        "b/c",
                        "hop",
                        "target",
                    ),
                )
            )
            + "\n",
            encoding="utf-8",
        )
        ambiguous_jobs_result = run_cli(
            args.moon,
            [
                "impact",
                str(ambiguous_jobs_input),
                "compat",
                "source",
            ],
        )
        expect(
            ambiguous_jobs_result.returncode == 0
            and '  - namespace="a/b" · name="c"\n'
            in ambiguous_jobs_result.stdout
            and '  - namespace="a" · name="b/c"\n'
            in ambiguous_jobs_result.stdout,
            "plain CLI job labels must keep namespace and name distinct: "
            f"{ambiguous_jobs_result.stdout}\n{ambiguous_jobs_result.stderr}",
        )
        unknown_report = temp_root / "unknown-report.html"
        unknown_report.write_text("previous-valid-report", encoding="utf-8")
        unknown_report_result = run_cli(
            args.moon,
            [
                "report",
                str(ROOT / "examples" / "orders.ndjson"),
                str(unknown_report),
                "s3",
                "missing-dataset",
            ],
        )
        expect(
            unknown_report_result.returncode == 2
            and "dataset not found" in unknown_report_result.stderr
            and unknown_report.read_text(encoding="utf-8")
            == "previous-valid-report",
            "HTML report must preserve an existing output on unknown targets",
        )
        report_alias_before = hostile_report_input.read_bytes()
        report_alias_result = run_cli(
            args.moon,
            [
                "report",
                str(hostile_report_input),
                str(hostile_report_input),
                "hostile",
                hostile_focus,
            ],
        )
        expect(
            report_alias_result.returncode == 2
            and "must be distinct" in report_alias_result.stderr
            and hostile_report_input.read_bytes() == report_alias_before,
            "HTML report must not overwrite its events input",
        )
        wide_report_input = temp_root / "wide-report.ndjson"
        wide_report_input.write_text(
            "\n".join(
                json.dumps(
                    {
                        "eventType": "COMPLETE",
                        "eventTime": f"2026-12-24T22:{index:02d}:00Z",
                        "producer": "https://example.com/producer",
                        "schemaURL": (
                            "https://openlineage.io/spec/2-0-2/"
                            "OpenLineage.json#/$defs/RunEvent"
                        ),
                        "run": {
                            "runId": (
                                f"{index + 1:08x}-8888-4888-8888-"
                                "888888888888"
                            )
                        },
                        "job": {
                            "namespace": "wide-report",
                            "name": f"job{index}",
                        },
                        "inputs": [
                            {"namespace": "wide-report", "name": "source"}
                        ],
                        "outputs": [
                            {
                                "namespace": "wide-report",
                                "name": (
                                    f"out{index}-" + ("x" * 60)
                                    if index == 0
                                    else f"out{index}"
                                ),
                            }
                        ],
                    },
                    separators=(",", ":"),
                )
                for index in range(18)
            )
            + "\n",
            encoding="utf-8",
        )
        wide_report = temp_root / "wide-report.html"
        wide_result = run_cli(
            args.moon,
            [
                "report",
                str(wide_report_input),
                str(wide_report),
                "wide-report",
                "source",
            ],
        )
        wide_html = (
            wide_report.read_text(encoding="utf-8")
            if wide_report.exists()
            else ""
        )
        expect(
            wide_result.returncode == 0
            and "report: 18 downstream datasets, 18 affected jobs"
            in wide_result.stdout
            and wide_html.count('class="node downstream"') == 12
            and "+6 more downstream datasets" in wide_html
            and (
                "namespace=&quot;wide-report&quot; · name=&quot;out0-"
                + ("x" * 60)
                + "&quot;"
            )
            in wide_html
            and "…</text>" in wide_html
            and len(wide_html.encode("utf-8")) < 10_000,
            "bounded wide HTML report exceeded its display budget or lost "
            "overflow counts",
        )
        oversized_report_input = temp_root / "oversized-report.ndjson"
        oversized_report_prefix = (
            '{"eventType":"COMPLETE","eventTime":"2026-12-24T22:00:00Z",'
            '"producer":"https://example.com/producer","schemaURL":'
            '"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent",'
            '"run":{"runId":"99999999-9999-4999-8999-999999999999"},'
            '"job":{"namespace":"report-budget","name":"job"},'
            '"inputs":[{"namespace":"report-budget","name":"source"}],'
            '"outputs":[{"namespace":"report-budget","name":"'
        )
        oversized_report_suffix = '"}]}'
        oversized_report_lines = []
        for index in range(3):
            run_id = f"{index + 1:08x}-9999-4999-8999-999999999999"
            line = (
                oversized_report_prefix.replace(
                    "99999999-9999-4999-8999-999999999999",
                    run_id,
                )
                + ("long&" + ("&" * 700_000) + f"-{index}")
                + oversized_report_suffix
            )
            expect(
                len(line.encode("utf-8")) <= 1_048_576,
                "report budget fixture exceeded the line limit",
            )
            oversized_report_lines.append(line)
        oversized_report_input.write_text(
            "\n".join(oversized_report_lines) + "\n",
            encoding="utf-8",
        )
        oversized_report = temp_root / "oversized-report.html"
        oversized_report.write_text("previous-budget-report", encoding="utf-8")
        oversized_report_result = run_cli(
            args.moon,
            [
                "report",
                str(oversized_report_input),
                str(oversized_report),
                "report-budget",
                "source",
            ],
            timeout=60,
        )
        expect(
            oversized_report_result.returncode == 2
            and "8388608-byte limit" in oversized_report_result.stderr
            and oversized_report.read_text(encoding="utf-8")
            == "previous-budget-report",
            "oversized HTML entity expansion must preserve the previous output: "
            f"{oversized_report_result.stderr}",
        )
        preflight_report_input = temp_root / "preflight-report.ndjson"
        # Each 300k-ampersand upstream label passes the old one-occurrence
        # estimate (about 7.2 MiB total) but expands beyond 8 MiB because
        # upstream dataset labels appear in both the SVG tooltip and HTML list.
        preflight_long_inputs = [
            {
                "namespace": "report-preflight",
                "name": f"source-{index}-" + ("&" * 300_000),
            }
            for index in range(3)
        ]
        preflight_events = [
            {
                "eventType": "COMPLETE",
                "eventTime": "2026-12-24T22:00:00Z",
                "producer": "https://example.com/producer",
                "schemaURL": (
                    "https://openlineage.io/spec/2-0-2/"
                    "OpenLineage.json#/$defs/RunEvent"
                ),
                "run": {
                    "runId": "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
                },
                "job": {
                    "namespace": "report-preflight",
                    "name": "merge",
                },
                "inputs": preflight_long_inputs,
                "outputs": [
                    {"namespace": "report-preflight", "name": "hop"}
                ],
            },
            {
                "eventType": "COMPLETE",
                "eventTime": "2026-12-24T22:01:00Z",
                "producer": "https://example.com/producer",
                "schemaURL": (
                    "https://openlineage.io/spec/2-0-2/"
                    "OpenLineage.json#/$defs/RunEvent"
                ),
                "run": {
                    "runId": "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
                },
                "job": {
                    "namespace": "report-preflight",
                    "name": "publish",
                },
                "inputs": [
                    {"namespace": "report-preflight", "name": "hop"}
                ],
                "outputs": [
                    {"namespace": "report-preflight", "name": "target"}
                ],
            },
        ]
        preflight_lines = [
            json.dumps(event, separators=(",", ":")) + "\n"
            for event in preflight_events
        ]
        expect(
            all(
                len(line.encode("utf-8")) <= 1_048_576
                for line in preflight_lines
            ),
            "report preflight fixture exceeded the event line limit",
        )
        preflight_report_input.write_text(
            "".join(preflight_lines),
            encoding="utf-8",
        )
        preflight_report = temp_root / "preflight-report.html"
        preflight_report.write_text(
            "previous-preflight-report",
            encoding="utf-8",
        )
        preflight_report_result = run_cli(
            args.moon,
            [
                "report",
                str(preflight_report_input),
                str(preflight_report),
                "report-preflight",
                "target",
            ],
            timeout=60,
        )
        expect(
            preflight_report_result.returncode == 2
            and "estimated upper bound:" in preflight_report_result.stderr
            and preflight_report.read_text(encoding="utf-8")
            == "previous-preflight-report",
            "dataset label amplification must be rejected by the pre-render "
            "upper bound while preserving the previous output: "
            f"{preflight_report_result.stderr}",
        )
        downstream_budget_input = temp_root / "downstream-budget.ndjson"
        downstream_budget_event = {
            "eventType": "COMPLETE",
            "eventTime": "2026-12-24T22:00:00Z",
            "producer": "https://example.com/producer",
            "schemaURL": (
                "https://openlineage.io/spec/2-0-2/"
                "OpenLineage.json#/$defs/RunEvent"
            ),
            "run": {
                "runId": "cccccccc-cccc-4ccc-8ccc-cccccccccccc"
            },
            "job": {
                "namespace": "report-downstream",
                "name": "fanout",
            },
            "inputs": [
                {"namespace": "report-downstream", "name": "source"}
            ],
            # Downstream labels appear once as full SVG tooltips, so the same
            # three 300k-ampersand labels expand to about half the upstream
            # size and must remain a successful, under-budget report.
            "outputs": [
                {
                    "namespace": "report-downstream",
                    "name": f"downstream-{index}-" + ("&" * 300_000),
                }
                for index in range(3)
            ],
        }
        downstream_budget_line = json.dumps(
            downstream_budget_event,
            separators=(",", ":"),
        ) + "\n"
        expect(
            len(downstream_budget_line.encode("utf-8")) <= 1_048_576,
            "downstream report budget fixture exceeded the event line limit",
        )
        downstream_budget_input.write_text(
            downstream_budget_line,
            encoding="utf-8",
        )
        downstream_budget_report = temp_root / "downstream-budget.html"
        downstream_budget_result = run_cli(
            args.moon,
            [
                "report",
                str(downstream_budget_input),
                str(downstream_budget_report),
                "report-downstream",
                "source",
            ],
            timeout=60,
        )
        downstream_budget_bytes = (
            downstream_budget_report.read_bytes()
            if downstream_budget_report.is_file()
            else b""
        )
        expect(
            downstream_budget_result.returncode == 0
            and len(downstream_budget_bytes) < 8_388_608
            and b'<svg class="graph"' in downstream_budget_bytes
            and b"Content-Security-Policy" in downstream_budget_bytes
            and b"report: 3 downstream datasets, 1 affected jobs"
            in downstream_budget_result.stdout.encode("utf-8"),
            "large downstream labels within the actual output budget must not "
            "be rejected by an upstream-only double count: "
            f"{downstream_budget_result.stderr}",
        )

        snapshot = temp_root / "graph.snapshot.json"
        snapshot_result = run_cli(
            args.moon,
            ["snapshot", str(ROOT / "examples" / "orders.ndjson"), str(snapshot)],
        )
        expect(
            snapshot_result.returncode == 0,
            f"snapshot failed:\n{snapshot_result.stdout}\n{snapshot_result.stderr}",
        )
        replay = run_cli(args.moon, ["replay", str(snapshot)])
        expect(replay.returncode == 0, f"replay failed:\n{replay.stdout}\n{replay.stderr}")
        expect(
            "replayed: 4 events, 3 jobs, 4 datasets" in replay.stdout,
            "wrong replay summary",
        )
        snapshot_report = temp_root / "snapshot-impact-report.html"
        snapshot_report_result = run_cli(
            args.moon,
            [
                "--snapshot",
                str(snapshot),
                "report",
                str(snapshot_report),
                "s3",
                "raw/orders",
            ],
        )
        snapshot_report_text = (
            snapshot_report.read_text(encoding="utf-8")
            if snapshot_report.exists()
            else ""
        )
        expect(
            snapshot_report_result.returncode == 0
            and "report: 3 downstream datasets, 3 affected jobs"
            in snapshot_report_result.stdout
            and '<svg class="graph"' in snapshot_report_text
            and "namespace=&quot;orders&quot; · name=&quot;clean&quot;"
            in snapshot_report_text
            and "graph.snapshot.json" in snapshot_report_text,
            "snapshot-backed HTML report failed:\n"
            f"{snapshot_report_result.stdout}\n"
            f"{snapshot_report_result.stderr}",
        )
        expect(
            snapshot_report_text
            == report_text.replace("orders.ndjson", "graph.snapshot.json"),
            "snapshot-backed report changed graph content beyond its source label",
        )
        in_place_events = temp_root / "snapshot-in-place.ndjson"
        in_place_events.write_bytes(
            (ROOT / "examples" / "orders.ndjson").read_bytes()
        )
        in_place_before = in_place_events.read_bytes()
        in_place_result = run_cli(
            args.moon,
            ["snapshot", str(in_place_events), str(in_place_events)],
        )
        expect(
            in_place_result.returncode == 2
            and in_place_result.stdout == ""
            and "must be distinct" in in_place_result.stderr
            and in_place_events.read_bytes() == in_place_before,
            "snapshot must not overwrite its NDJSON input in place: "
            f"{in_place_result.stderr}",
        )
        alias_dir = temp_root / "snapshot-alias-dir"
        alias_dir.mkdir()
        in_place_alias_result = run_cli(
            args.moon,
            [
                "snapshot",
                str(in_place_events),
                str(alias_dir / ".." / in_place_events.name),
            ],
        )
        expect(
            in_place_alias_result.returncode == 2
            and "must be distinct" in in_place_alias_result.stderr
            and in_place_events.read_bytes() == in_place_before,
            "snapshot must reject a relative alias of its input: "
            f"{in_place_alias_result.stderr}",
        )
        update_events = temp_root / "update-in-place.ndjson"
        update_events.write_bytes(in_place_before)
        update_in_place = run_cli(
            args.moon,
            [
                "snapshot-update",
                str(snapshot),
                str(update_events),
                str(update_events),
            ],
        )
        expect(
            update_in_place.returncode == 2
            and update_in_place.stdout == ""
            and "events input and snapshot output paths must be distinct"
            in update_in_place.stderr
            and update_events.read_bytes() == in_place_before,
            "snapshot-update must not overwrite its events input: "
            f"{update_in_place.stderr}",
        )
        same_inputs_output = temp_root / "same-inputs.snapshot.json"
        same_inputs = run_cli(
            args.moon,
            [
                "snapshot-update",
                str(snapshot),
                str(snapshot),
                str(same_inputs_output),
            ],
        )
        expect(
            same_inputs.returncode == 2
            and same_inputs.stdout == ""
            and "snapshot and events input paths must be distinct"
            in same_inputs.stderr
            and not same_inputs_output.exists(),
            "snapshot-update must reject aliased base snapshot and events inputs: "
            f"{same_inputs.stderr}",
        )
        long_ext = ".snapshot.json"
        long_name_len = min(240, 250 - len(str(temp_root)) - 1)
        expect(
            long_name_len > len(long_ext) + 20,
            "test temp directory is too long for the near-limit filename guard",
        )
        long_snapshot = temp_root / (
            "x" * (long_name_len - len(long_ext)) + long_ext
        )
        long_snapshot_result = run_cli(
            args.moon,
            [
                "snapshot",
                str(ROOT / "examples" / "orders.ndjson"),
                str(long_snapshot),
            ],
        )
        expect(
            long_snapshot_result.returncode == 0
            and long_snapshot.is_file()
            and list(temp_root.glob(".moonlineage-tmp-*")) == [],
            "atomic snapshot output failed for a near-limit destination name: "
            f"{long_snapshot_result.stderr}",
        )
        long_parent_length = 257
        long_component = long_parent_length - len(str(temp_root)) - 1
        expect(
            1 <= long_component <= 255,
            "test temp directory cannot fit the max-path parent guard",
        )
        long_parent = temp_root / ("d" * long_component)
        long_parent.mkdir()
        max_path_output = long_parent / "0"
        max_path_roundtrip = run_cli(
            args.moon,
            [
                "roundtrip",
                str(ROOT / "compat" / "run-event.json"),
                str(max_path_output),
            ],
        )
        expect(
            max_path_roundtrip.returncode == 0
            and max_path_output.is_file()
            and len(str(max_path_output)) == 259
            and json.loads(max_path_output.read_text(encoding="utf-8"))
            == json.loads(
                (ROOT / "compat" / "run-event.json").read_text(encoding="utf-8")
            ),
            "atomic roundtrip failed at the Windows max-path boundary or "
            "collided with its output name: "
            f"{max_path_roundtrip.stderr}",
        )
        max_path_snapshot = long_parent / "x"
        max_path_snapshot_result = run_cli(
            args.moon,
            [
                "snapshot",
                str(ROOT / "examples" / "orders.ndjson"),
                str(max_path_snapshot),
            ],
        )
        expect(
            max_path_snapshot_result.returncode == 0
            and max_path_snapshot.is_file()
            and sorted(path.name for path in long_parent.iterdir())
            == ["0", "x"],
            "atomic snapshot failed at the Windows max-path boundary: "
            f"{max_path_snapshot_result.stderr}",
        )
        for label, command, expected_stdout in (
            (
                "impact",
                ["impact", "s3", "raw/orders"],
                impact.stdout,
            ),
            (
                "impact-json",
                ["impact-json", "s3", "raw/orders"],
                impact_json.stdout,
            ),
            (
                "upstream",
                ["upstream", "ml", "fraud-model-v3"],
                upstream.stdout,
            ),
            (
                "upstream-json",
                ["upstream-json", "ml", "fraud-model-v3"],
                upstream_json.stdout,
            ),
            (
                "status",
                ["status", "orders", "clean"],
                status.stdout,
            ),
            (
                "status-json",
                ["status-json", "orders", "clean"],
                status_json.stdout,
            ),
        ):
            snapshot_query = run_cli(
                args.moon,
                ["--snapshot", str(snapshot), *command],
            )
            expect(
                snapshot_query.returncode == 0
                and snapshot_query.stdout == expected_stdout,
                f"snapshot-backed {label} query failed or differed:\n"
                f"{snapshot_query.stdout}\n{snapshot_query.stderr}",
            )
        invalid_snapshot_query = run_cli(
            args.moon,
            [
                "--snapshot",
                str(ROOT / "examples" / "orders.ndjson"),
                "impact",
                "s3",
                "raw/orders",
            ],
        )
        expect(
            invalid_snapshot_query.returncode == 2
            and invalid_snapshot_query.stdout == ""
            and "invalid snapshot JSON" in invalid_snapshot_query.stderr,
            "invalid snapshot query input must fail cleanly",
        )
        invalid_snapshot_report = temp_root / "invalid-snapshot-report.html"
        invalid_snapshot_report.write_text(
            "previous-snapshot-report",
            encoding="utf-8",
        )
        invalid_snapshot_report_result = run_cli(
            args.moon,
            [
                "--snapshot",
                str(ROOT / "examples" / "orders.ndjson"),
                "report",
                str(invalid_snapshot_report),
                "s3",
                "raw/orders",
            ],
        )
        expect(
            invalid_snapshot_report_result.returncode == 2
            and "invalid snapshot JSON"
            in invalid_snapshot_report_result.stderr
            and invalid_snapshot_report.read_text(encoding="utf-8")
            == "previous-snapshot-report",
            "invalid snapshot report must preserve the existing HTML output",
        )
        unknown_snapshot_query = run_cli(
            args.moon,
            [
                "--snapshot",
                str(snapshot),
                "impact",
                "s3",
                "does-not-exist",
            ],
        )
        expect(
            unknown_snapshot_query.returncode == 2
            and unknown_snapshot_query.stdout == ""
            and "dataset not found" in unknown_snapshot_query.stderr,
            "snapshot-backed query must reject an unknown dataset target",
        )
        first_order = (
            ROOT / "examples" / "orders.ndjson"
        ).read_text(encoding="utf-8").splitlines()[0]
        new_event = {
            "eventType": "COMPLETE",
            "eventTime": "2026-12-03T09:00:00Z",
            "producer": "https://github.com/404-32/byc003",
            "schemaURL": (
                "https://openlineage.io/spec/2-0-2/"
                "OpenLineage.json#/$defs/RunEvent"
            ),
            "run": {
                "runId": "44444444-4444-4444-8444-444444444444",
            },
            "job": {"namespace": "orders", "name": "export_daily"},
            "inputs": [{"namespace": "ml", "name": "fraud-model-v3"}],
            "outputs": [
                {"namespace": "s3", "name": "reports/fraud-daily"}
            ],
        }
        new_events = temp_root / "snapshot-update.ndjson"
        new_events.write_text(
            first_order
            + "\n"
            + json.dumps(new_event, separators=(",", ":"))
            + "\n",
            encoding="utf-8",
        )
        snapshot_before_update = snapshot.read_bytes()
        updated_snapshot = temp_root / "updated.snapshot.json"
        update_result = run_cli(
            args.moon,
            [
                "snapshot-update",
                str(snapshot),
                str(new_events),
                str(updated_snapshot),
            ],
        )
        expect(
            update_result.returncode == 0
            and "snapshot updated: 5 unique OpenLineage events from 2 new inputs"
            in update_result.stdout,
            f"snapshot update failed:\n"
            f"{update_result.stdout}\n{update_result.stderr}",
        )
        expect(
            snapshot.read_bytes() == snapshot_before_update,
            "snapshot update modified its input snapshot",
        )
        expect(
            b"\n" not in updated_snapshot.read_bytes(),
            "snapshot update emitted indentation-expanded JSON",
        )
        updated_replay = run_cli(
            args.moon,
            ["replay", str(updated_snapshot)],
        )
        expect(
            updated_replay.returncode == 0
            and "replayed: 5 events, 4 jobs, 5 datasets" in updated_replay.stdout,
            f"updated snapshot replay failed:\n"
            f"{updated_replay.stdout}\n{updated_replay.stderr}",
        )
        updated_impact = run_cli(
            args.moon,
            [
                "--snapshot",
                str(updated_snapshot),
                "impact",
                "ml",
                "fraud-model-v3",
            ],
        )
        expect(
            updated_impact.returncode == 0
            and 'namespace="s3" · name="reports/fraud-daily"'
            in updated_impact.stdout
            and 'namespace="orders" · name="export_daily"'
            in updated_impact.stdout,
            f"updated snapshot query missed appended lineage:\n"
            f"{updated_impact.stdout}\n{updated_impact.stderr}",
        )
        idempotent_snapshot = temp_root / "idempotent.snapshot.json"
        idempotent_update = run_cli(
            args.moon,
            [
                "snapshot-update",
                str(updated_snapshot),
                str(new_events),
                str(idempotent_snapshot),
            ],
        )
        expect(
            idempotent_update.returncode == 0
            and "snapshot updated: 5 unique OpenLineage events from 2 new inputs"
            in idempotent_update.stdout
            and idempotent_snapshot.read_bytes()
            == updated_snapshot.read_bytes(),
            "reapplying snapshot inputs must be idempotent",
        )
        invalid_update_events = temp_root / "invalid-update.ndjson"
        invalid_update_events.write_text(
            first_order + "\n{\"broken\":\n",
            encoding="utf-8",
        )
        updated_before_invalid = updated_snapshot.read_bytes()
        invalid_update = run_cli(
            args.moon,
            [
                "snapshot-update",
                str(updated_snapshot),
                str(invalid_update_events),
                str(updated_snapshot),
            ],
        )
        expect(
            invalid_update.returncode == 2
            and updated_snapshot.read_bytes() == updated_before_invalid,
            "failed snapshot update must preserve the destination snapshot",
        )
        concurrent_base_events = temp_root / "concurrent-base.ndjson"
        concurrent_base_events.write_text(
            first_order + "\n",
            encoding="utf-8",
        )
        concurrent_snapshot = temp_root / "concurrent-update.snapshot.json"
        concurrent_base = run_cli(
            args.moon,
            [
                "snapshot",
                str(concurrent_base_events),
                str(concurrent_snapshot),
            ],
        )
        expect(
            concurrent_base.returncode == 0,
            f"concurrent snapshot base creation failed:\n"
            f"{concurrent_base.stdout}\n{concurrent_base.stderr}",
        )
        concurrent_updates = []
        for index in range(4):
            event = {
                "eventType": "COMPLETE",
                "eventTime": f"2026-12-03T09:1{index}:00Z",
                "producer": "https://github.com/404-32/byc003",
                "schemaURL": (
                    "https://openlineage.io/spec/2-0-2/"
                    "OpenLineage.json#/$defs/RunEvent"
                ),
                "run": {
                    "runId": (
                        "44444444-4444-4444-8444-"
                        f"55555555555{index}"
                    ),
                },
                "job": {
                    "namespace": "orders",
                    "name": f"concurrent_{index}",
                },
                "inputs": [],
                "outputs": [
                    {
                        "namespace": "s3",
                        "name": f"concurrent-{index}",
                    }
                ],
            }
            path = temp_root / f"concurrent-update-{index}.ndjson"
            path.write_text(
                json.dumps(event, separators=(",", ":")) + "\n",
                encoding="utf-8",
            )
            concurrent_updates.append(path)
        processes = [
            subprocess.Popen(
                [
                    args.moon,
                    "run",
                    "cmd/main",
                    "--",
                    "snapshot-update",
                    str(concurrent_snapshot),
                    str(update_path),
                    str(concurrent_snapshot),
                ],
                cwd=ROOT,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                encoding="utf-8",
            )
            for update_path in concurrent_updates
        ]
        concurrent_results = [
            process.communicate(timeout=30)
            for process in processes
        ]
        expect(
            all(process.returncode == 0 for process in processes),
            "concurrent in-place snapshot updates must all succeed: "
            f"{[(process.returncode, result) for process, result in zip(processes, concurrent_results)]}",
        )
        concurrent_payload = json.loads(
            concurrent_snapshot.read_text(encoding="utf-8")
        )
        concurrent_jobs = {
            event["job"]["name"]
            for event in concurrent_payload["events"]
        }
        expect(
            len(concurrent_payload["events"]) == 5
            and {
                f"concurrent_{index}" for index in range(4)
            }.issubset(concurrent_jobs),
            "serialized in-place snapshot updates lost an update: "
            f"{concurrent_jobs}",
        )
        shared_snapshot = temp_root / "full-and-update-shared.snapshot.json"
        shared_base = run_cli(
            args.moon,
            [
                "snapshot",
                str(concurrent_base_events),
                str(shared_snapshot),
            ],
        )
        expect(
            shared_base.returncode == 0,
            f"shared snapshot base creation failed:\n"
            f"{shared_base.stdout}\n{shared_base.stderr}",
        )
        shared_before = shared_snapshot.read_bytes()
        shared_lock = (
            Path(tempfile.gettempdir())
            / (
                "moonlineage-snapshot-output-"
                f"{lock_shard_for_path(shared_snapshot)}.lock"
            )
        )
        shared_processes: list[subprocess.Popen[str]] = []
        try:
            with hold_exclusive_lock(shared_lock):
                shared_processes = [
                    subprocess.Popen(
                        [
                            args.moon,
                            "run",
                            "cmd/main",
                            "--",
                            "snapshot",
                            str(concurrent_base_events),
                            str(shared_snapshot),
                        ],
                        cwd=ROOT,
                        stdout=subprocess.PIPE,
                        stderr=subprocess.PIPE,
                        text=True,
                        encoding="utf-8",
                    ),
                    subprocess.Popen(
                        [
                            args.moon,
                            "run",
                            "cmd/main",
                            "--",
                            "snapshot-update",
                            str(shared_snapshot),
                            str(concurrent_updates[0]),
                            str(shared_snapshot),
                        ],
                        cwd=ROOT,
                        stdout=subprocess.PIPE,
                        stderr=subprocess.PIPE,
                        text=True,
                        encoding="utf-8",
                    ),
                ]
                time.sleep(1.5)
                expect(
                    all(process.poll() is None for process in shared_processes),
                    "snapshot and snapshot-update must both wait for the "
                    "shared output lock",
                )
                expect(
                    shared_snapshot.read_bytes() == shared_before,
                    "a snapshot command modified its output while another "
                    "process held the shared lock",
                )
            shared_results = [
                process.communicate(timeout=120)
                for process in shared_processes
            ]
            expect(
                all(
                    process.returncode == 0
                    for process in shared_processes
                ),
                "serialized snapshot and snapshot-update must both succeed: "
                f"{[(process.returncode, result) for process, result in zip(shared_processes, shared_results)]}",
            )
            shared_payload = json.loads(
                shared_snapshot.read_text(encoding="utf-8")
            )
            expect(
                len(shared_payload["events"]) in (1, 2),
                "serialized snapshot and snapshot-update produced an "
                "invalid final event count",
            )
        finally:
            for process in shared_processes:
                if process.poll() is None:
                    process.kill()
            for process in shared_processes:
                if process.poll() is None:
                    process.communicate(timeout=10)
        unicode_lower = temp_root / "ä-output.snapshot.json"
        unicode_upper = temp_root / "Ä-output.snapshot.json"
        unicode_base = run_cli(
            args.moon,
            [
                "snapshot",
                str(concurrent_base_events),
                str(unicode_lower),
            ],
        )
        expect(
            unicode_base.returncode == 0,
            f"Unicode snapshot base creation failed:\n"
            f"{unicode_base.stdout}\n{unicode_base.stderr}",
        )
        if not unicode_upper.exists():
            unicode_base_upper = run_cli(
                args.moon,
                [
                    "snapshot",
                    str(concurrent_base_events),
                    str(unicode_upper),
                ],
            )
            expect(
                unicode_base_upper.returncode == 0,
                f"Unicode uppercase snapshot base creation failed:\n"
                f"{unicode_base_upper.stdout}\n{unicode_base_upper.stderr}",
            )
        unicode_before = (
            unicode_lower.read_bytes(),
            unicode_upper.read_bytes(),
        )
        unicode_lock = (
            Path(tempfile.gettempdir())
            / (
                "moonlineage-snapshot-output-"
                f"{lock_shard_for_path(unicode_lower)}.lock"
            )
        )
        unicode_process: subprocess.Popen[str] | None = None
        try:
            with hold_exclusive_lock(unicode_lock):
                unicode_process = subprocess.Popen(
                    [
                        args.moon,
                        "run",
                        "cmd/main",
                        "--",
                        "snapshot-update",
                        str(unicode_upper),
                        str(concurrent_updates[0]),
                        str(unicode_upper),
                    ],
                    cwd=ROOT,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    text=True,
                    encoding="utf-8",
                )
                time.sleep(1.5)
                expect(
                    unicode_process.poll() is None,
                    "Unicode/case output aliases must use the same "
                    "directory lock",
                )
                expect(
                    (
                        unicode_lower.read_bytes(),
                        unicode_upper.read_bytes(),
                    )
                    == unicode_before,
                    "a Unicode/case alias modified its output while the "
                    "directory lock was held",
                )
            unicode_stdout, unicode_stderr = unicode_process.communicate(
                timeout=120
            )
            expect(
                unicode_process.returncode == 0
                and "snapshot updated: 2 unique OpenLineage events"
                in unicode_stdout,
                "serialized Unicode/case alias update failed:\n"
                f"{unicode_stdout}\n{unicode_stderr}",
            )
            if os.name == "nt":
                expect(
                    unicode_lower.samefile(unicode_upper),
                    "Windows Unicode output spellings must resolve to one file",
                )
            unicode_payload = json.loads(
                unicode_upper.read_text(encoding="utf-8")
            )
            expect(
                len(unicode_payload["events"]) == 2,
                "Unicode/case alias update lost the merged event",
            )
        finally:
            if unicode_process is not None and unicode_process.poll() is None:
                unicode_process.kill()
                unicode_process.communicate(timeout=10)
        if os.name != "nt":
            swapped_input = temp_root / "input-path-swap.ndjson"
            swapped_input.write_bytes(concurrent_base_events.read_bytes())
            replacement_input = temp_root / "input-path-swap-replacement.ndjson"
            replacement_input.write_bytes(concurrent_updates[0].read_bytes())
            swap_process: subprocess.Popen[str] | None = None
            try:
                with hold_exclusive_lock(swapped_input):
                    swap_process = subprocess.Popen(
                        [
                            args.moon,
                            "run",
                            "cmd/main",
                            "--",
                            "validate",
                            str(swapped_input),
                        ],
                        cwd=ROOT,
                        stdout=subprocess.PIPE,
                        stderr=subprocess.PIPE,
                        text=True,
                        encoding="utf-8",
                    )
                    time.sleep(1.5)
                    os.replace(replacement_input, swapped_input)
                swap_stdout, swap_stderr = swap_process.communicate(
                    timeout=120
                )
                expect(
                    swap_process.returncode == 2
                    and (
                        "input path identity changed before reading"
                        in swap_stderr
                        or "input changed while reading" in swap_stderr
                    ),
                    "input path replacement during a locked read must fail "
                    "instead of returning stale events:\n"
                    f"{swap_stdout}\n{swap_stderr}",
                )
            finally:
                if swap_process is not None and swap_process.poll() is None:
                    swap_process.kill()
                    swap_process.communicate(timeout=10)
        if os.name != "nt":
            readonly_lock = (
                Path(tempfile.gettempdir())
                / (
                    "moonlineage-snapshot-output-"
                    f"{lock_shard_for_path(concurrent_snapshot)}.lock"
                )
            )
            previous_mode = (
                readonly_lock.stat().st_mode & 0o777
                if readonly_lock.exists()
                else None
            )
            if not readonly_lock.exists():
                readonly_lock.write_bytes(b"")
            readonly_lock.chmod(0o444)
            try:
                readonly_update = run_cli(
                    args.moon,
                    [
                        "snapshot-update",
                        str(concurrent_snapshot),
                        str(concurrent_updates[0]),
                        str(concurrent_snapshot),
                    ],
                )
                expect(
                    readonly_update.returncode == 0
                    and "snapshot updated: 5 unique OpenLineage events"
                    in readonly_update.stdout,
                    "read-only snapshot coordination lock blocked update: "
                    f"{readonly_update.stdout}\n{readonly_update.stderr}",
                )
            finally:
                if previous_mode is None:
                    readonly_lock.unlink(missing_ok=True)
                else:
                    readonly_lock.chmod(previous_mode)
        empty_temp_snapshot = temp_root / "empty-temp-base.snapshot.json"
        empty_temp_base = run_cli(
            args.moon,
            [
                "snapshot",
                str(concurrent_base_events),
                str(empty_temp_snapshot),
            ],
        )
        expect(
            empty_temp_base.returncode == 0,
            "failed to create the empty-temp snapshot fixture",
        )
        empty_temp_output = temp_root / "empty-temp-updated.snapshot.json"
        empty_temp_env = os.environ.copy()
        if os.name == "nt":
            empty_temp_env["TEMP"] = ""
            empty_temp_env["TMP"] = ""
        else:
            empty_temp_env["TMPDIR"] = ""
        empty_temp_update = subprocess.run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                "snapshot-update",
                str(empty_temp_snapshot),
                str(concurrent_updates[1]),
                str(empty_temp_output),
            ],
            cwd=ROOT,
            check=False,
            capture_output=True,
            text=True,
            encoding="utf-8",
            env=empty_temp_env,
        )
        if os.name == "nt":
            expect(
                empty_temp_update.returncode == 2
                and "cannot determine the system temporary directory"
                in empty_temp_update.stderr
                and not empty_temp_output.exists(),
                "empty Windows TEMP/TMP must reject snapshot-update before "
                "writing: "
                f"{empty_temp_update.stdout}\n{empty_temp_update.stderr}",
            )
        else:
            expect(
                empty_temp_update.returncode == 0
                and empty_temp_output.is_file(),
                "empty POSIX TMPDIR must fall back to /tmp for snapshot "
                "locking: "
                f"{empty_temp_update.stdout}\n{empty_temp_update.stderr}",
            )
        reserved_lock_output = (
            Path(tempfile.gettempdir())
            / "moonlineage-snapshot-output-dead.lock"
        )
        reserved_before = reserved_lock_output.read_bytes() if reserved_lock_output.exists() else None
        reserved_update = run_cli(
            args.moon,
            [
                "snapshot-update",
                str(empty_temp_snapshot),
                str(concurrent_updates[2]),
                str(reserved_lock_output),
            ],
        )
        expect(
            reserved_update.returncode == 2
            and "collides with the coordination lock" in reserved_update.stderr
            and (
                reserved_lock_output.read_bytes()
                if reserved_lock_output.exists()
                else None
            )
            == reserved_before,
            "reserved coordination lock names must be rejected as snapshot "
            f"outputs: {reserved_update.stderr}",
        )
        reserved_manifest_output = (
            Path(tempfile.gettempdir())
            / "moonlineage-adapter-aaaaaaaa-0000-4000-8000-000000000099.txn.json"
        )
        reserved_manifest_before = (
            reserved_manifest_output.read_bytes()
            if reserved_manifest_output.exists()
            else None
        )
        reserved_manifest_update = run_cli(
            args.moon,
            [
                "snapshot-update",
                str(empty_temp_snapshot),
                str(concurrent_updates[3]),
                str(reserved_manifest_output),
            ],
        )
        expect(
            reserved_manifest_update.returncode == 2
            and "collides with the coordination lock"
            in reserved_manifest_update.stderr
            and (
                reserved_manifest_output.read_bytes()
                if reserved_manifest_output.exists()
                else None
            )
            == reserved_manifest_before,
            "adapter manifest names must be reserved from snapshot outputs: "
            f"{reserved_manifest_update.stderr}",
        )
        reserved_roundtrip_output = (
            Path(tempfile.gettempdir()) / ".moonlineage-txn-reserved.tmp"
        )
        reserved_roundtrip_before = (
            reserved_roundtrip_output.read_bytes()
            if reserved_roundtrip_output.exists()
            else None
        )
        reserved_roundtrip = run_cli(
            args.moon,
            [
                "roundtrip",
                str(ROOT / "examples" / "orders.ndjson"),
                str(reserved_roundtrip_output),
            ],
        )
        expect(
            reserved_roundtrip.returncode == 2
            and "reserved MoonLineage temporary filename"
            in reserved_roundtrip.stderr
            and (
                reserved_roundtrip_output.read_bytes()
                if reserved_roundtrip_output.exists()
                else None
            )
            == reserved_roundtrip_before,
            "roundtrip outputs must reject reserved temporary filenames: "
            f"{reserved_roundtrip.stderr}",
        )
        big_number_prefix = (
            '{"eventType":"COMPLETE","eventTime":"2026-12-19T10:00:00Z",'
            '"producer":"https://example.com/producer","schemaURL":'
            '"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent",'
            '"run":{"runId":"11111111-1111-4111-8111-111111111111"},'
            '"job":{"namespace":"check","name":"large"},"x":'
        )
        big_numbers = temp_root / "big-numbers.ndjson"
        big_numbers.write_text(
            "\n".join(
                big_number_prefix + value + "}"
                for value in (
                    "9007199254740992",
                    "9007199254740993",
                    "9007199254740992.0",
                    "1e-400",
                    "0",
                    "-0.00",
                    "1e20",
                    "100000000000000000000",
                    "1e400",
                    "10e399",
                    "2e400",
                )
            )
            + "\n",
            encoding="utf-8",
        )
        big_number_validate = run_cli(
            args.moon,
            ["validate-json", str(big_numbers)],
        )
        expect(
            big_number_validate.returncode == 0
            and json.loads(big_number_validate.stdout)
            == {
                "schema": "moonlineage.validation-report.v1",
                "valid": True,
                "input_events": 11,
                "run_events": 7,
                "jobs": 1,
                "datasets": 0,
            },
            "exact numeric values were collapsed during deduplication:\n"
            f"{big_number_validate.stdout}\n{big_number_validate.stderr}",
        )
        big_number_snapshot = temp_root / "big-numbers.snapshot.json"
        big_number_result = run_cli(
            args.moon,
            ["snapshot", str(big_numbers), str(big_number_snapshot)],
        )
        expect(
            big_number_result.returncode == 0,
            f"big-number snapshot failed:\n"
            f"{big_number_result.stdout}\n{big_number_result.stderr}",
        )
        big_snapshot_text = big_number_snapshot.read_text(encoding="utf-8")
        expect(
            len(json.loads(big_snapshot_text)["events"]) == 7
            and '"x":9007199254740992' in big_snapshot_text
            and '"x":9007199254740993' in big_snapshot_text
            and '"x":1e-400' in big_snapshot_text
            and '"x":1e20' in big_snapshot_text
            and '"x":1e400' in big_snapshot_text
            and '"x":2e400' in big_snapshot_text,
            "snapshot lost exact numeric literals",
        )
        big_number_replay = run_cli(
            args.moon,
            ["replay", str(big_number_snapshot)],
        )
        expect(
            big_number_replay.returncode == 0
            and "replayed: 7 events, 1 jobs, 0 datasets"
            in big_number_replay.stdout,
            f"big-number replay failed:\n"
            f"{big_number_replay.stdout}\n{big_number_replay.stderr}",
        )
        expect(
            list(temp_root.glob(".moonlineage-tmp-*")) == [],
            "snapshot left a temporary output file",
        )

        deep_event = json.loads(
            (ROOT / "compat" / "run-event.json").read_text(encoding="utf-8")
        )
        deep_event["x-deep"] = json.loads("[" * 255 + "0" + "]" * 255)
        deep_input = temp_root / "deep-event.ndjson"
        deep_input.write_text(
            json.dumps(deep_event, separators=(",", ":")),
            encoding="utf-8",
        )
        deep_snapshot = temp_root / "deep.snapshot.json"
        deep_snapshot_result = run_cli(
            args.moon,
            ["snapshot", str(deep_input), str(deep_snapshot)],
        )
        expect(
            deep_snapshot_result.returncode == 0,
            f"maximum-depth snapshot failed:\n"
            f"{deep_snapshot_result.stdout}\n{deep_snapshot_result.stderr}",
        )
        deep_replay_result = run_cli(
            args.moon,
            ["replay", str(deep_snapshot)],
        )
        expect(
            deep_replay_result.returncode == 0
            and "replayed: 1 events, 1 jobs, 2 datasets" in deep_replay_result.stdout,
            f"maximum-depth replay failed:\n"
            f"{deep_replay_result.stdout}\n{deep_replay_result.stderr}",
        )
        deep_snapshot_value = json.loads(
            deep_snapshot.read_text(encoding="utf-8")
        )
        expect(
            deep_snapshot_value["events"] == [deep_event],
            "maximum-depth snapshot changed event content",
        )

        budget_input = temp_root / "snapshot-budget.ndjson"
        budget_template = (
            '{"eventType":"COMPLETE","eventTime":"2026-12-18T10:00:00Z",'
            '"producer":"https://example.com/producer","schemaURL":'
            '"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent",'
            '"run":{"runId":"RUN_ID"},"job":{"namespace":"check","name":"budget"},'
            '"x":[' + ",".join(["1e20"] * 500) + "]}"
        )
        budget_input.write_text(
            "\n".join(
                budget_template.replace(
                    "RUN_ID",
                    f"{index + 1:08x}-1111-4111-8111-111111111111",
                )
                for index in range(200)
            )
            + "\n",
            encoding="utf-8",
        )
        budget_snapshot = temp_root / "budget.snapshot.json"
        budget_snapshot_result = run_cli(
            args.moon,
            ["snapshot", str(budget_input), str(budget_snapshot)],
        )
        expect(
            budget_snapshot_result.returncode == 0,
            f"compact snapshot failed:\n"
            f"{budget_snapshot_result.stdout}\n{budget_snapshot_result.stderr}",
        )
        expect(
            budget_snapshot.stat().st_size <= budget_input.stat().st_size + 1024,
            "compact snapshot expanded beyond its input budget",
        )
        budget_text = budget_snapshot.read_text(encoding="utf-8")
        expect(
            "1e20" in budget_text
            and "100000000000000000000" not in budget_text
            and "\n" not in budget_text,
            "snapshot did not preserve compact numeric literals",
        )
        budget_replay = run_cli(
            args.moon,
            ["replay", str(budget_snapshot)],
        )
        expect(
            budget_replay.returncode == 0
            and "replayed: 200 events, 1 jobs, 0 datasets" in budget_replay.stdout,
            f"compact snapshot replay failed:\n"
            f"{budget_replay.stdout}\n{budget_replay.stderr}",
        )

        concurrent_snapshot = temp_root / "concurrent.snapshot.json"
        processes = [
            subprocess.Popen(
                [
                    args.moon,
                    "run",
                    "cmd/main",
                    "--",
                    "snapshot",
                    str(ROOT / "examples" / "orders.ndjson"),
                    str(concurrent_snapshot),
                ],
                cwd=ROOT,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                encoding="utf-8",
            )
            for _ in range(3)
        ]
        for process in processes:
            stdout, stderr = process.communicate(timeout=120)
            expect(
                process.returncode == 0,
                f"concurrent snapshot failed:\n{stdout}\n{stderr}",
            )
        concurrent_replay = run_cli(
            args.moon,
            ["replay", str(concurrent_snapshot)],
        )
        expect(
            concurrent_replay.returncode == 0,
            f"concurrent snapshot is not replayable:\n"
            f"{concurrent_replay.stdout}\n{concurrent_replay.stderr}",
        )
        expect(
            list(temp_root.glob(".moonlineage-tmp-*")) == [],
            "concurrent snapshot left temporary output files",
        )

        blocked_snapshot = temp_root / "snapshot-target"
        blocked_snapshot.mkdir()
        blocked_result = run_cli(
            args.moon,
            [
                "snapshot",
                str(ROOT / "examples" / "orders.ndjson"),
                str(blocked_snapshot),
            ],
        )
        expect(
            blocked_result.returncode == 2,
            "snapshot rename failure must exit with status 2",
        )
        expect(
            list(temp_root.glob(".moonlineage-tmp-*")) == [],
            "failed snapshot left a temporary output file",
        )

        corrupt = temp_root / "corrupt.snapshot.json"
        corrupt.write_text(
            '{"schema":"moonlineage.snapshot.v999","openlineageSpecVersion":"2.0.2","events":[]}',
            encoding="utf-8",
        )
        corrupt_result = run_cli(args.moon, ["replay", str(corrupt)])
        expect(corrupt_result.returncode == 2, "corrupt snapshot must fail")
        expect("unsupported" in corrupt_result.stderr, "missing corruption diagnostic")

        static_job = temp_root / "static-job.ndjson"
        static_job.write_text(
            json.dumps(
                {
                    "eventTime": "2026-12-15T23:00:00Z",
                    "producer": "https://example.com/producer",
                    "schemaURL": (
                        "https://openlineage.io/spec/2-0-2/"
                        "OpenLineage.json#/$defs/JobEvent"
                    ),
                    "job": {"namespace": "orders", "name": "static_only"},
                    "inputs": [{"namespace": "s3", "name": "raw/static"}],
                    "outputs": [{"namespace": "s3", "name": "curated/static"}],
                }
            )
            + "\n",
            encoding="utf-8",
        )
        static_status = run_cli(
            args.moon,
            ["status", str(static_job), "orders", "static_only"],
        )
        expect(
            static_status.returncode == 0,
            f"static job status failed:\n{static_status.stdout}\n"
            f"{static_status.stderr}",
        )
        expect(
            "Lifecycle: unknown" in static_status.stdout
            and "Active runs: 0" in static_status.stdout
            and "Current run: none" in static_status.stdout,
            "static job status invented a run or lost its definition",
        )
        static_status_json = run_cli(
            args.moon,
            ["status-json", str(static_job), "orders", "static_only"],
        )
        expect(
            static_status_json.returncode == 0,
            f"static status-json failed:\n{static_status_json.stdout}\n"
            f"{static_status_json.stderr}",
        )
        expect(
            json.loads(static_status_json.stdout)
            == {
                "schema": "moonlineage.job-status.v1",
                "job": {"namespace": "orders", "name": "static_only"},
                "lifecycle": "unknown",
                "active_runs": 0,
                "current_run_id": None,
                "latest_event_type": None,
                "latest_event_time": None,
            },
            "static status-json invented values",
        )
        missing_status_json = run_cli(
            args.moon,
            ["status-json", str(static_job), "orders", "missing"],
        )
        expect(
            missing_status_json.returncode == 2
            and missing_status_json.stdout == "",
            "unknown job status-json must fail without partial stdout",
        )

        directory_input = temp_root / "directory-input"
        directory_input.mkdir()
        directory_result = run_cli(
            args.moon,
            ["validate", str(directory_input)],
        )
        expect(
            directory_result.returncode == 2,
            "directory input must exit with status 2",
        )
        expect(
            "regular file" in directory_result.stderr,
            "directory input diagnostic is missing",
        )
        if hasattr(os, "mkfifo"):
            fifo_input = temp_root / "blocking-input.fifo"
            os.mkfifo(fifo_input)
            try:
                fifo_result = run_cli(
                    args.moon,
                    ["validate", str(fifo_input)],
                    timeout=10,
                )
            except subprocess.TimeoutExpired as error:
                raise AssertionError(
                    "non-regular FIFO input blocked before the regular-file check"
                ) from error
            expect(
                fifo_result.returncode == 2
                and "regular file" in fifo_result.stderr,
                "FIFO input must fail fast with a regular-file diagnostic: "
                f"{fifo_result.stderr}",
            )

        deleted_schema = temp_root / "deleted-schema.json"
        deleted_payload = json.loads(
            (ROOT / "compat" / "schema-before.json").read_text(encoding="utf-8")
        )
        deleted_payload["facets"]["schema"]["_deleted"] = True
        deleted_schema.write_text(
            json.dumps(deleted_payload),
            encoding="utf-8",
        )
        deleted_result = run_cli(
            args.moon,
            [
                "schema-check",
                str(ROOT / "compat" / "schema-before.json"),
                str(deleted_schema),
            ],
        )
        expect(
            deleted_result.returncode == 2,
            "deleted schema facet must exit with status 2",
        )
        expect(
            "deleted schema facet" in deleted_result.stderr,
            "deleted schema facet diagnostic is missing",
        )

        deep_schema = temp_root / "deep-schema.json"
        parts = ['{"fields":[']
        for index in range(127):
            parts.append(f'{{"name":"f{index}","type":"STRUCT","fields":[')
        parts.append('{"name":"leaf","type":"LONG"}')
        parts.extend("]}" for _ in range(127))
        parts.append("]}")
        deep_schema.write_text("".join(parts), encoding="utf-8")
        deep_result = run_cli(
            args.moon,
            ["schema-check", str(deep_schema), str(deep_schema)],
        )
        expect(
            deep_result.returncode == 2
            and "nesting depth exceeds the 256-level limit" in deep_result.stderr,
            "excessive schema nesting must fail with a controlled diagnostic",
        )
        near_limit_schema = temp_root / "near-limit-schema.json"
        parts = ['{"fields":[']
        for index in range(126):
            parts.append(f'{{"name":"f{index}","type":"STRUCT","fields":[')
        parts.append('{"name":"leaf","type":"LONG"}')
        parts.extend("]}" for _ in range(126))
        parts.append("]}")
        near_limit_schema.write_text("".join(parts), encoding="utf-8")
        near_limit_result = run_cli(
            args.moon,
            [
                "schema-check",
                str(near_limit_schema),
                str(near_limit_schema),
            ],
        )
        expect(
            near_limit_result.returncode == 0
            and json.loads(near_limit_result.stdout)["compatible"] is True,
            "schema nesting at depth 255 must remain accepted",
        )
        shorthand_schema = temp_root / "shorthand-deleted.json"
        shorthand_schema.write_text(
            '{"fields":[{"name":"id","type":"LONG"}],"_deleted":true}',
            encoding="utf-8",
        )
        shorthand_result = run_cli(
            args.moon,
            [
                "schema-check",
                str(shorthand_schema),
                str(shorthand_schema),
            ],
        )
        expect(
            shorthand_result.returncode == 2
            and "deleted schema facet" in shorthand_result.stderr,
            "schema shorthand must honor supplied deletion metadata",
        )
        exact_ordinal_schema = temp_root / "exact-ordinal-schema.json"
        exact_ordinal_schema.write_text(
            '{"fields":['
            '{"name":"scaled","type":"LONG","ordinal_position":1.2e1},'
            '{"name":"zero","type":"LONG","ordinal_position":-0.0},'
            '{"name":"huge","type":"LONG","ordinal_position":1e400}'
            ']}',
            encoding="utf-8",
        )
        exact_ordinal_result = run_cli(
            args.moon,
            [
                "schema-check",
                str(exact_ordinal_schema),
                str(exact_ordinal_schema),
            ],
        )
        expect(
            exact_ordinal_result.returncode == 0
            and json.loads(exact_ordinal_result.stdout)["compatible"] is True,
            "exact decimal integer ordinal values must be accepted: "
            f"{exact_ordinal_result.stdout}\n{exact_ordinal_result.stderr}",
        )

        control_payload = (
            '{"eventType":"COMPLETE","eventTime":"2026-12-15T23:00:00Z",'
            '"producer":"https://example.com/producer","schemaURL":'
            '"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent",'
            '"run":{"runId":"11111111-1111-4111-8111-111111111111"},'
            '"job":{"namespace":"matrix","name":"inject"},'
            '"inputs":[{"namespace":"matrix","name":"input"}],'
            '"outputs":[{"namespace":"matrix","name":'
            '"evil\\n  - s3/forged\\\" slash\\\\ \\u001b[31m\\u009b32m'
            '\\u061c\\u200e\\u200f\\u202e"}]}'
        )
        control_input = temp_root / "control-label.ndjson"
        control_input.write_text(control_payload + "\n", encoding="utf-8")
        control_result = run_cli(
            args.moon,
            ["impact", str(control_input), "matrix", "input"],
        )
        expect(
            control_result.returncode == 0,
            f"control-character query failed:\n{control_result.stdout}\n"
            f"{control_result.stderr}",
        )
        expect(
            "\x1b" not in control_result.stdout
            and "\x9b" not in control_result.stdout
            and "\u061c" not in control_result.stdout
            and "\u200e" not in control_result.stdout
            and "\u200f" not in control_result.stdout
            and "\u202e" not in control_result.stdout
            and (
                '- namespace="matrix" · name="evil'
                "\\u{000a}  - s3/forged\\\" slash\\\\ "
                "\\u{001b}[31m\\u{009b}32m"
                "\\u{061c}\\u{200e}\\u{200f}\\u{202e}"
            )
            in control_result.stdout,
            "CLI output did not escape control characters safely",
        )
        control_json = run_cli(
            args.moon,
            ["impact-json", str(control_input), "matrix", "input"],
        )
        expect(
            control_json.returncode == 0,
            "impact-json must preserve control characters as valid JSON data",
        )
        expect(
            "\x1b" not in control_json.stdout
            and "\x9b" not in control_json.stdout
            and "\u061c" not in control_json.stdout
            and "\u200e" not in control_json.stdout
            and "\u200f" not in control_json.stdout
            and "\u202e" not in control_json.stdout
            and "\\u061c\\u200e\\u200f\\u202e" in control_json.stdout,
            "structured JSON output must escape control and bidi characters",
        )
        expect(
            json.loads(control_json.stdout)["datasets"]
            == [
                {
                    "namespace": "matrix",
                    "name": (
                        "evil\n  - s3/forged\" slash\\ \x1b[31m\x9b32m"
                        "\u061c\u200e\u200f\u202e"
                    ),
                }
            ],
            "impact-json changed structured names",
        )

        hostile_field = (
            "dup\x1b[31m\nFORGED\x9b32m"
            "\u061c\u200e\u200f\u202e"
        )
        error_control_event = {
            "eventType": "COMPLETE",
            "eventTime": "2026-12-20T10:00:00Z",
            "producer": "https://example.com/producer",
            "schemaURL": (
                "https://openlineage.io/spec/2-0-2/"
                "OpenLineage.json#/$defs/RunEvent"
            ),
            "run": {"runId": "11111111-1111-4111-8111-111111111111"},
            "job": {"namespace": "matrix", "name": "hostile-error"},
            "outputs": [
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
                                {"name": hostile_field, "type": "LONG"},
                                {"name": hostile_field, "type": "LONG"},
                            ],
                        }
                    },
                }
            ],
        }
        error_control_input = temp_root / "error-control.ndjson"
        error_control_input.write_text(
            json.dumps(error_control_event, separators=(",", ":")) + "\n",
            encoding="utf-8",
        )
        error_control = run_cli(
            args.moon,
            ["validate", str(error_control_input)],
        )
        expect(
            error_control.returncode == 2
            and error_control.stdout == ""
            and "\x1b" not in error_control.stderr
            and "\x9b" not in error_control.stderr
            and "\u061c" not in error_control.stderr
            and "\u200e" not in error_control.stderr
            and "\u200f" not in error_control.stderr
            and "\u202e" not in error_control.stderr
            and error_control.stderr.count("\n") == 1
            and (
                "\\u{001b}[31m\\u{000a}FORGED\\u{009b}32m"
                "\\u{061c}\\u{200e}\\u{200f}\\u{202e}"
            )
            in error_control.stderr,
            "error diagnostics must escape untrusted control characters: "
            f"{error_control.stderr!r}",
        )
        hostile_sql = temp_root / "error-control.sql"
        hostile_sql.write_text("SELECT a FROM t \x1b[31m", encoding="utf-8")
        hostile_sql_result = run_cli(
            args.moon,
            ["column-lineage", str(hostile_sql)],
        )
        expect(
            hostile_sql_result.returncode == 2
            and "\x1b" not in hostile_sql_result.stderr
            and hostile_sql_result.stderr.count("\n") == 1
            and "unsupported SQL character '\\u{001b}'"
            in hostile_sql_result.stderr,
            "column-lineage errors must escape untrusted SQL characters: "
            f"{hostile_sql_result.stderr!r}",
        )

    print("MoonLineage CLI end-to-end checks: passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
