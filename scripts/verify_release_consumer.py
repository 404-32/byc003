#!/usr/bin/env python3
"""Verify an exact Mooncakes release from a clean temporary consumer project."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = "404-32/moonlineage"


def release_files(source: Path) -> list[str]:
    files = set()
    for pattern in ("*.mbt", "*.mbti", "moon.pkg", "moon.mod"):
        for path in source.rglob(pattern):
            relative = path.relative_to(source)
            if any(
                part == "_build" or part == ".mooncakes" or part.startswith(".git")
                for part in relative.parts
            ):
                continue
            files.add(relative.as_posix())
    return sorted(files)


def run(
    command: list[str],
    cwd: Path,
    expected: int = 0,
) -> subprocess.CompletedProcess[str]:
    environment = os.environ.copy()
    if os.name == "nt":
        environment["GIT_CONFIG_COUNT"] = "1"
        environment["GIT_CONFIG_KEY_0"] = "http.sslBackend"
        environment["GIT_CONFIG_VALUE_0"] = "openssl"
    result = subprocess.run(
        command,
        cwd=cwd,
        check=False,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        env=environment,
    )
    if result.returncode != expected:
        raise AssertionError(
            f"command returned {result.returncode}, expected {expected}: "
            f"{' '.join(command)}\n"
            f"{result.stdout}\n{result.stderr}"
        )
    return result


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def git_blob(source: Path, relative: str) -> bytes:
    result = subprocess.run(
        ["git", "cat-file", "blob", f"HEAD:{relative}"],
        cwd=source,
        check=False,
        capture_output=True,
    )
    if result.returncode != 0:
        raise AssertionError(
            f"cannot read committed source bytes for {relative}:\n"
            f"{result.stderr.decode('utf-8', errors='replace')}"
        )
    return result.stdout


def consumer_test_source() -> str:
    return """///|
test "published graph query API" {
  let graph = @moonlineage.LineageGraph::new()
  let input = @moonlineage.DatasetId::new("check", "input")
  let output = @moonlineage.DatasetId::new("check", "output")
  let event = @moonlineage.LineageEvent::new(
    "2026-12-11T13:00:00Z",
    "https://github.com/404-32/byc003",
    @moonlineage.Complete,
    "73333333-3333-4333-8333-333333333333",
    @moonlineage.JobId::new("check", "copy"),
    [@moonlineage.DatasetRef::new(input)],
    [@moonlineage.DatasetRef::new(output)],
  )
  ignore(graph.ingest([event]))
  assert_eq(graph.downstream_datasets(input), [output])
  assert_eq(
    graph.impacted_jobs(input),
    [@moonlineage.JobId::new("check", "copy")],
  )
  assert_true(
    @moonlineage.validate_openlineage_python_time(
      "2026-12-22T10:00:00Z",
    ) is Ok(_),
  )
  assert_true(
    @moonlineage.validate_openlineage_python_time(
      "2016-12-31T23:59:60Z",
    ) is Err(_),
  )
}

///|
test "published static event and snapshot invariants" {
  let source =
    #|{"eventTime":"2026-12-15T23:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent","job":{"namespace":"check","name":"static"},"inputs":[{"namespace":"check","name":"input"}],"outputs":[{"namespace":"check","name":"output"}]}
  let event = @moonlineage.decode_openlineage_event_text(source).unwrap()
  let graph = @moonlineage.LineageGraph::new()
  graph.apply_openlineage_event(event)
  graph.apply_openlineage_event(event)
  assert_eq(graph.loaded_event_count(), 1)
  let job = @moonlineage.JobId::new("check", "static")
  assert_true(graph.job_status(job) is Some(_))
  let exposed = graph.source_events()
  exposed.clear()
  assert_eq(graph.source_events().length(), 1)
  let parent_upper =
    #|{"eventType":"START","eventTime":"2026-12-25T15:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"21111111-1111-4111-8111-111111111111","facets":{"parent":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-2-0/ParentRunFacet.json#/$defs/ParentRunFacet","run":{"runId":"2AAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA"},"job":{"namespace":"parent","name":"job"},"root":{"run":{"runId":"2BBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB"},"job":{"namespace":"root","name":"job"}}}}},"job":{"namespace":"check","name":"published-parent-uuid"}}
  let parent_lower =
    #|{"eventType":"START","eventTime":"2026-12-25T15:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"21111111-1111-4111-8111-111111111111","facets":{"parent":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-2-0/ParentRunFacet.json#/$defs/ParentRunFacet","run":{"runId":"2aaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"},"job":{"namespace":"parent","name":"job"},"root":{"run":{"runId":"2bbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"},"job":{"namespace":"root","name":"job"}}}}},"job":{"namespace":"check","name":"published-parent-uuid"}}
  let parent_graph = @moonlineage.LineageGraph::new()
  parent_graph.apply_openlineage_event(
    @moonlineage.decode_openlineage_event_text(parent_upper).unwrap(),
  )
  parent_graph.apply_openlineage_event(
    @moonlineage.decode_openlineage_event_text(parent_lower).unwrap(),
  )
  assert_eq(parent_graph.loaded_event_count(), 1)
  assert_true(
    parent_graph.snapshot_json_text().contains(
      "2AAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA",
    ),
  )
}

///|
test "published parsed JSON schema API" {
  let schema =
    #|{"fields":[{"name":"payload","type":"STRUCT","fields":[{"name":"id","type":"LONG"}]}]}
  let fields = @moonlineage.decode_schema_json(@json.parse(schema)).unwrap()
  assert_eq(fields.length(), 1)
}

///|
test "published exact-number and mixed-family guards" {
  let schema =
    #|{"fields":[{"name":"huge","type":"LONG","ordinal_position":1e400}]}
  assert_eq(@moonlineage.decode_schema_text(schema).unwrap().length(), 1)
  let fractional =
    #|{"fields":[{"name":"bad","type":"LONG","ordinal_position":9007199254740992.5}]}
  match @moonlineage.decode_schema_text(fractional) {
    Ok(_) => fail("fractional ordinal_position was accepted")
    Err(_) => ()
  }
  let run_extension =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-20T10:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"88888888-8888-4888-8888-888888888888"},"job":{"namespace":"orders","name":"clean"},"dataset":{"namespace":"s3","name":"bad"}}
  let run_event = @moonlineage.decode_run_event_text(run_extension).unwrap()
  assert_eq(
    @json.parse(@moonlineage.encode_run_event_text(run_event)),
    @json.parse(run_extension),
  )
  let ambiguous_job =
    #|{"eventTime":"2026-12-20T10:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent","job":{"namespace":"orders","name":"clean"},"dataset":{"namespace":"s3","name":"bad"}}
  match @moonlineage.decode_openlineage_event_text(ambiguous_job) {
    Ok(_) => fail("ambiguous JobEvent/DatasetEvent payload was accepted")
    Err(_) => ()
  }
}

///|
test "published graph views detach mutable event containers" {
  let input = @moonlineage.DatasetId::new("check", "input")
  let output = @moonlineage.DatasetId::new("check", "output")
  let event = @moonlineage.LineageEvent::new(
    "2026-12-21T10:00:00Z",
    "https://github.com/404-32/byc003",
    @moonlineage.Complete,
    "73333333-3333-4333-8333-333333333333",
    @moonlineage.JobId::new("check", "copy"),
    [@moonlineage.DatasetRef::new(input)],
    [@moonlineage.DatasetRef::new(output)],
  )
  let graph = @moonlineage.LineageGraph::new()
  ignore(graph.ingest([event]))
  assert_true(graph.contains_dataset(input))
  assert_true(graph.contains_dataset(output))
  assert_false(
    graph.contains_dataset(
      @moonlineage.DatasetId::new("check", "missing"),
    ),
  )
  let before = graph.snapshot_json_text()
  event.inputs.clear()
  event.outputs.clear()
  event.run_facets.set("late", Json::string("mutation"))
  assert_eq(graph.snapshot_json_text(), before)
  let exposed = graph.source_events()
  match exposed[0] {
    Run(view) => {
      view.inputs.clear()
      view.outputs.clear()
      view.run_facets.set("late", Json::string("view-mutation"))
    }
    _ => fail("expected a RunEvent view")
  }
  assert_eq(graph.snapshot_json_text(), before)
}

///|
test "published global Run UUID ownership is enforced" {
  let graph = @moonlineage.LineageGraph::new()
  let lower = "abcdef01-2345-4678-8abc-0123456789ab"
  let upper = "ABCDEF01-2345-4678-8ABC-0123456789AB"
  let start = @moonlineage.LineageEvent::new(
    "2026-12-21T10:00:00Z",
    "https://github.com/404-32/byc003",
    @moonlineage.Start,
    lower,
    @moonlineage.JobId::new("check", "owner-a"),
    [],
    [],
  )
  let conflicting = @moonlineage.LineageEvent::new(
    "2026-12-21T10:01:00Z",
    "https://github.com/404-32/byc003",
    @moonlineage.Complete,
    upper,
    @moonlineage.JobId::new("check", "owner-b"),
    [],
    [],
  )
  assert_true(graph.apply(start))
  match graph.apply_openlineage_event_checked(@moonlineage.Run(conflicting)) {
    Ok(_) => fail("cross-job Run UUID reuse was accepted")
    Err(_) => ()
  }
  assert_eq(graph.loaded_event_count(), 1)
  assert_eq(graph.event_count(), 1)
}
"""


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--moon", default="moon")
    parser.add_argument("--source-root", default=str(ROOT))
    parser.add_argument("--version")
    parser.add_argument("--output")
    args = parser.parse_args()

    source = Path(args.source_root).resolve()
    manifest = (source / "moon.mod").read_text(encoding="utf-8")
    match = re.search(r'^version\s*=\s*"([^"]+)"', manifest, re.MULTILINE)
    if not match:
        raise AssertionError("local moon.mod has no version")
    version = args.version or match.group(1)

    status = run(["git", "status", "--porcelain"], source).stdout.strip()
    if status:
        raise AssertionError("source checkout must be clean before release verification")
    commit = run(["git", "rev-parse", "HEAD"], source).stdout.strip()

    with tempfile.TemporaryDirectory(prefix="moonlineage-release-") as temp:
        consumer = Path(temp)
        (consumer / "moon.mod").write_text(
            'name = "404-32/releasecheck"\n\n'
            'version = "0.1.0"\n\n'
            'preferred_target = "wasm"\n',
            encoding="utf-8",
        )
        (consumer / "consumer.mbt").write_text(
            "// Public API release verification.\n",
            encoding="utf-8",
        )
        run([args.moon, "add", f"{PACKAGE}@{version}"], consumer)

        installed_root = consumer / ".mooncakes" / "404-32" / "moonlineage"
        if not installed_root.is_dir():
            raise AssertionError(f"exact package was not installed at {installed_root}")
        installed_manifest = (installed_root / "moon.mod").read_text(encoding="utf-8")
        if f'version = "{version}"' not in installed_manifest:
            raise AssertionError(f"installed version does not match requested {version}")

        hashes = {}
        for relative in release_files(source):
            local_path = source / relative
            installed_path = installed_root / relative
            if not local_path.is_file() or not installed_path.is_file():
                raise AssertionError(f"release file is missing: {relative}")
            source_bytes = git_blob(source, relative)
            local_hash = hashlib.sha256(source_bytes).hexdigest()
            installed_hash = sha256(installed_path)
            if local_hash != installed_hash:
                raise AssertionError(
                    f"published file differs from committed source: {relative}"
                )
            hashes[relative] = local_hash

        (consumer / "moon.pkg").write_text(
            'import {\n'
            '  "404-32/moonlineage",\n'
            '  "moonbitlang/core/json",\n'
            '} for "test"\n',
            encoding="utf-8",
        )
        (consumer / "consumer_test.mbt").write_text(
            consumer_test_source(),
            encoding="utf-8",
        )
        run([args.moon, "check", "--deny-warn"], consumer)
        test_result = run([args.moon, "test"], consumer)
        if "Total tests: 6, passed: 6, failed: 0." not in test_result.stdout:
            raise AssertionError(
                f"published consumer tests did not all pass:\n{test_result.stdout}"
            )
        native_test_result = run(
            [args.moon, "test", "--target", "native"],
            consumer,
        )
        if (
            "Total tests: 6, passed: 6, failed: 0."
            not in native_test_result.stdout
        ):
            raise AssertionError(
                "published consumer native tests did not all pass:\n"
                f"{native_test_result.stdout}"
            )

        cli_results: dict[str, bool] = {}

        def run_installed_cli(name: str, cli_args: list[str], expected: str) -> None:
            result = run(
                [args.moon, "run", "cmd/main", "--", *cli_args],
                installed_root,
            )
            if expected not in result.stdout:
                raise AssertionError(
                    f"published CLI {name} output missing {expected!r}:\n"
                    f"{result.stdout}\n{result.stderr}"
                )
            cli_results[name] = True

        run_installed_cli("demo", ["demo"], "Graph: 3 events, 3 jobs, 4 datasets")
        run_installed_cli(
            "validate",
            ["validate", "examples/orders.ndjson"],
            "valid: 4 events, 4 run events, 3 jobs, 4 datasets",
        )
        run_installed_cli(
            "validate-json",
            ["validate-json", "examples/orders.ndjson"],
            '"input_events": 4',
        )
        run_installed_cli(
            "impact",
            ["impact", "examples/orders.ndjson", "s3", "raw/orders"],
            'namespace="ml" · name="fraud-model-v3"',
        )
        run_installed_cli(
            "impact-json",
            [
                "impact-json",
                "examples/orders.ndjson",
                "s3",
                "raw/orders",
            ],
            '"direction": "downstream"',
        )
        report_path = consumer / "installed-impact.html"
        run_installed_cli(
            "report",
            [
                "report",
                "examples/orders.ndjson",
                str(report_path),
                "s3",
                "raw/orders",
            ],
            "report: 3 downstream datasets, 3 affected jobs",
        )
        expected_report = installed_root / "examples" / "orders-impact-report.html"
        report_bytes = report_path.read_bytes() if report_path.is_file() else b""
        report_text = report_bytes.decode("utf-8", errors="replace")
        if (
            not report_bytes
            or report_bytes != expected_report.read_bytes()
            or '<svg class="graph"' not in report_text
            or "Content-Security-Policy" not in report_text
        ):
            raise AssertionError(
                "published HTML impact report differs from the packaged "
                "example or lost its graph/CSP"
            )
        missing_dataset = run(
            [
                args.moon,
                "run",
                "cmd/main",
                "--",
                "impact-json",
                "examples/orders.ndjson",
                "s3",
                "missing-from-installed-release",
            ],
            installed_root,
            expected=2,
        )
        if (
            missing_dataset.returncode != 2
            or missing_dataset.stdout != ""
            or "dataset not found" not in missing_dataset.stderr
        ):
            raise AssertionError(
                "installed CLI did not reject an unknown dataset target:\n"
                f"{missing_dataset.stdout}\n{missing_dataset.stderr}"
            )
        run_installed_cli(
            "upstream",
            ["upstream", "examples/orders.ndjson", "ml", "fraud-model-v3"],
            'namespace="s3" · name="raw/orders"',
        )
        run_installed_cli(
            "upstream-json",
            [
                "upstream-json",
                "examples/orders.ndjson",
                "ml",
                "fraud-model-v3",
            ],
            '"direction": "upstream"',
        )
        run_installed_cli(
            "status",
            ["status", "examples/orders.ndjson", "orders", "clean"],
            "Lifecycle: succeeded",
        )
        run_installed_cli(
            "status-json",
            ["status-json", "examples/orders.ndjson", "orders", "clean"],
            '"lifecycle": "succeeded"',
        )
        roundtrip_path = consumer / "installed-roundtrip.json"
        run_installed_cli(
            "roundtrip",
            ["roundtrip", "compat/run-event.json", str(roundtrip_path)],
            "roundtrip: 1 OpenLineage events",
        )
        if json.loads(roundtrip_path.read_text(encoding="utf-8")) != json.loads(
            (installed_root / "compat" / "run-event.json").read_text(encoding="utf-8")
        ):
            raise AssertionError("published CLI roundtrip changed the event")
        snapshot_path = consumer / "installed.snapshot.json"
        run_installed_cli(
            "snapshot",
            ["snapshot", "examples/orders.ndjson", str(snapshot_path)],
            "snapshot: 4 OpenLineage events",
        )
        run_installed_cli(
            "replay",
            ["replay", str(snapshot_path)],
            "replayed: 4 events, 3 jobs, 4 datasets",
        )
        run_installed_cli(
            "snapshot-upstream",
            [
                "--snapshot",
                str(snapshot_path),
                "upstream",
                "ml",
                "fraud-model-v3",
            ],
            'namespace="s3" · name="raw/orders"',
        )
        snapshot_report_path = consumer / "installed-snapshot-impact.html"
        run_installed_cli(
            "snapshot-report",
            [
                "--snapshot",
                str(snapshot_path),
                "report",
                str(snapshot_report_path),
                "s3",
                "raw/orders",
            ],
            "report: 3 downstream datasets, 3 affected jobs",
        )
        snapshot_report_bytes = (
            snapshot_report_path.read_bytes()
            if snapshot_report_path.is_file()
            else b""
        )
        snapshot_report_text = snapshot_report_bytes.decode(
            "utf-8",
            errors="replace",
        )
        normalized_snapshot_report = snapshot_report_bytes.replace(
            b"installed.snapshot.json",
            b"orders.ndjson",
        )
        if (
            not snapshot_report_bytes
            or '<svg class="graph"' not in snapshot_report_text
            or "Content-Security-Policy" not in snapshot_report_text
            or normalized_snapshot_report != expected_report.read_bytes()
        ):
            raise AssertionError(
                "published snapshot-backed report is missing its graph/CSP "
                "or differs from the event-backed report beyond its source label"
            )
        updated_snapshot_path = consumer / "installed-updated.snapshot.json"
        run_installed_cli(
            "snapshot-update",
            [
                "snapshot-update",
                str(snapshot_path),
                "examples/orders.ndjson",
                str(updated_snapshot_path),
            ],
            "snapshot updated: 4 unique OpenLineage events from 4 new inputs",
        )
        if not updated_snapshot_path.is_file():
            raise AssertionError(
                "published snapshot-update did not create its output"
            )
        run_installed_cli(
            "schema-check",
            [
                "schema-check",
                "compat/schema-before.json",
                "compat/schema-compatible-after.json",
            ],
            '"compatible": true',
        )
        run_installed_cli(
            "column-lineage",
            ["column-lineage", "examples/column-lineage.sql"],
            '"customer_segment"',
        )

    report = {
        "schema": "moonlineage.release-consumer-verification.v1",
        "package": PACKAGE,
        "version": version,
        "source_commit": commit,
        "installed_exact_version": True,
        "public_api_test_passed": True,
        "native_public_api_test_passed": True,
        "installed_cli_commands": cli_results,
        "critical_file_sha256": hashes,
    }
    encoded = json.dumps(report, indent=2)
    print(encoded)
    if args.output:
        Path(args.output).write_text(encoded + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
