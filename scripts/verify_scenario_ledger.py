#!/usr/bin/env python3
"""Build and validate the formal maturity scenario inventory."""

from __future__ import annotations

import argparse
import json

import verify_column_lineage
import verify_column_oracle
import verify_column_scale
import verify_chronology_oracle
import verify_dedup_scale
import verify_decimal_scale
import verify_graph_ingest_scale
import verify_graph_oracle
import verify_graph_run_scale
import verify_graph_stress
import verify_input_matrix
import verify_report_budget_oracle
import verify_report_scale
import verify_schema_oracle
import verify_schema_scale
import verify_snapshot_matrix
import verify_snapshot_budget
import verify_snapshot_workflow

CLI_SCENARIOS = [
    "cli/demo",
    "cli/validate-example",
    "cli/validate-json",
    "cli/impact-downstream",
    "cli/impact-json",
    "cli/html-impact-report",
    "cli/html-report-bounded-rendering",
    "cli/html-report-output-budget",
    "cli/html-report-preflight-dataset-amplification",
    "cli/html-report-downstream-budget",
    "cli/unambiguous-dataset-labels",
    "cli/unknown-dataset-rejected",
    "cli/upstream-ancestry",
    "cli/upstream-json",
    "cli/status-complete",
    "cli/status-json",
    "cli/uuid-case-run-identity",
    "cli/cross-job-run-uuid-rejected",
    "cli/standard-facet-uuid-identity",
    "cli/help",
    "cli/schema-compatible-warning",
    "cli/schema-breaking",
    "cli/schema-nested-breaking",
    "cli/column-lineage-example",
    "cli/unknown-command",
    "cli/schema-dataset-mismatch",
    "cli/schema-duplicate-field",
    "cli/schema-deleted-facet",
    "cli/deep-schema-rejected",
    "cli/schema-depth-boundary",
    "cli/schema-shorthand-metadata",
    "cli/event-missing-schema-url",
    "cli/roundtrip-atomic",
    "cli/readonly-output-replacement",
    "cli/roundtrip-mixed-families",
    "cli/snapshot-replay",
    "cli/snapshot-query-commands",
    "cli/snapshot-backed-html-report",
    "cli/snapshot-query-invalid",
    "cli/snapshot-in-place-input-rejected",
    "cli/snapshot-update-merge",
    "cli/snapshot-update-idempotent",
    "cli/snapshot-update-invalid-preserves",
    "cli/snapshot-update-events-output-rejected",
    "cli/snapshot-update-inputs-identical-rejected",
    "cli/concurrent-snapshot-update-serialized",
    "cli/snapshot-and-update-share-output-lock",
    "cli/snapshot-unicode-alias-output-lock",
    "cli/snapshot-readonly-lock-file-accepted",
    "cli/snapshot-update-empty-temp-env",
    "cli/snapshot-lock-namespace-reserved",
    "cli/snapshot-manifest-namespace-reserved",
    "cli/roundtrip-reserved-temp-name-rejected",
    "cli/max-path-atomic-output",
    "cli/exact-number-dedup",
    "cli/snapshot-depth-boundary",
    "cli/snapshot-compact-budget",
    "cli/snapshot-concurrent-three-writers",
    "cli/snapshot-blocked-target-cleanup",
    "cli/snapshot-corrupt",
    "cli/status-static-job",
    "cli/directory-input-rejected",
    "cli/fifo-input-rejected",
    "cli/output-control-escaping",
    "cli/error-control-escaping",
    "cli/near-limit-destination-name",
    "cli/schema-ordinal-exact-integers",
    "cli/json-query-failure-clean",
    "cli/invalid-utf8",
    "cli/python-consumer-time-compat",
    "cli/illegal-leap-second-rejected",
    "cli/input-path-replacement-detected",
    "cli/empty-input",
    "cli/oversized-input",
    "cli/oversized-snapshot",
    "cli/unsupported-cte",
]

ADAPTER_SCENARIOS = [
    "adapter/csv-to-parquet-success",
    "adapter/start-schema-valid",
    "adapter/complete-schema-valid",
    "adapter/python-consumer-reconstruction",
    "adapter/explicit-run-metadata",
    "adapter/duplicate-output-path-rejected",
    "adapter/alias-path-collision-rejected",
    "adapter/unicode-case-alias-rejected",
    "adapter/nonexistent-leaf-alias-rejected",
    "adapter/hardlink-output-atomic",
    "adapter/handled-failure-rollback",
    "adapter/existing-output-transaction-commit",
    "adapter/readonly-existing-outputs-replaced",
    "adapter/published-cleanup-failure-visible",
    "adapter/existing-output-visible-during-update",
    "adapter/staged-interruption-recovery",
    "adapter/manifest-output-collision-rejected",
    "adapter/manifest-case-alias-rejected",
    "adapter/transaction-cross-role-backup-rejected",
    "adapter/transaction-self-manifest-backup-rejected",
    "adapter/transaction-oversized-manifest-rejected",
    "adapter/transaction-deep-manifest-rejected",
    "adapter/empty-temp-env-fallback-or-fail",
    "adapter/transaction-recovery-existing",
    "adapter/uuid-case-recovery",
    "adapter/published-phase-recovery",
    "adapter/published-missing-outputs-rejected",
    "adapter/transaction-recovery-partial",
    "adapter/overlapping-stale-transaction-rejected",
    "adapter/misnamed-stale-manifest-ignored",
    "adapter/transaction-invalid-manifest",
    "adapter/readonly-lock-file-accepted",
    "adapter/output-lock-path-collision-rejected",
    "adapter/manifest-namespace-reserved",
    "adapter/near-limit-parquet-name",
    "adapter/max-path-atomic-outputs",
    "adapter/event-parent-preflight",
    "adapter/parquet-parent-preflight",
    "adapter/invalid-run-id-rejected",
    "adapter/inverted-time-range-rejected",
    "adapter/leap-second-adjacent-ordering",
    "adapter/directory-input-rejected",
    "adapter/library-invalid-metadata-rejected",
    "adapter/library-path-collision-rejected",
    "adapter/diagnostic-control-escaping",
    "adapter/nullable-key-cleaning-values",
    "adapter/missing-column-clean-failure",
    "adapter/invalid-utf8-input-rejected",
    "adapter/gzip-csv-success",
    "adapter/gzip-decompression-cap",
    "adapter/concurrent-same-output-serialized",
    "adapter/concurrent-recover-retains-commit",
    "adapter/oversized-input-clean-failure",
    "adapter/native-module-tests",
    "adapter/native-cli-smoke",
]


def entries() -> list[tuple[str, str]]:
    result: list[tuple[str, str]] = []

    result.append(("cli", "matrix/valid-baseline"))
    for name, _, _ in verify_input_matrix.cases():
        result.append(("input-matrix", name))
    result.extend(
        [
            ("input-matrix", "long-line-limit"),
            ("input-matrix", "whitespace-padded-line-limit"),
            ("input-matrix", "blank-whitespace-line-limit"),
            ("input-matrix", "blank-line-flood"),
            ("input-matrix", "exact-line-boundary"),
            ("input-matrix", "utf8-byte-line-limit"),
            ("input-matrix", "event-count-limit"),
            ("input-matrix", "exact-event-count-boundary"),
            ("input-matrix", "roundtrip-10000-events"),
            ("input-matrix", "snapshot-event-count-limit"),
            ("input-matrix", "snapshot-update-event-count-limit"),
            ("input-matrix", "exact-snapshot-event-boundary"),
            ("input-matrix", "excessive-json-depth"),
        ]
    )

    for index in range(6):
        mode = "dag" if index % 2 == 0 else "cyclic"
        seed = 20261211 + index
        jobs = verify_graph_oracle.make_jobs(mode, seed)
        datasets = sorted(
            {value for job in jobs for value in job["inputs"] + job["outputs"]}
        )
        queries = list(dict.fromkeys([datasets[0], datasets[len(datasets) // 2], datasets[-1]]))
        for query in queries:
            result.append(
                ("graph-oracle", f"{mode}/{seed}/dataset-{query}/downstream")
            )
            result.append(
                ("graph-oracle", f"{mode}/{seed}/dataset-{query}/upstream")
            )

    for scenario in verify_chronology_oracle.scenarios():
        result.append(("chronology", scenario["name"]))

    for scenario in verify_schema_oracle.scenarios():
        result.append(("schema-oracle", scenario["name"]))

    for name in verify_schema_scale.SCENARIOS:
        result.append(("schema-scale", name))

    for name, _, _, _ in verify_snapshot_matrix.cases():
        result.append(("snapshot-matrix", f"snapshot/{name}"))

    result.append(("snapshot-budget", verify_snapshot_budget.SCENARIO))

    for name in verify_snapshot_workflow.scenario_ids():
        result.append(("snapshot-workflow", name))

    for name in verify_graph_stress.SCENARIO_NAMES:
        result.append(("stress", name))

    for name in verify_graph_ingest_scale.SCENARIO_NAMES:
        result.append(("graph-ingest-scale", name))
    result.append(("report-scale", verify_report_scale.SCENARIO))
    result.append(("report-budget-oracle", verify_report_budget_oracle.SCENARIO))

    result.append(("graph-run-scale", verify_graph_run_scale.SCENARIO))
    result.append(("dedup-scale", verify_dedup_scale.SCENARIO))
    result.append(("decimal-scale", verify_decimal_scale.SCENARIO))
    result.append(("package-archive", "package/self-contained"))

    for scenario in verify_column_oracle.scenarios():
        result.append(("column-oracle", scenario["name"]))

    for name in verify_column_scale.SCENARIO_NAMES:
        result.append(("column-scale", name))

    for name, _, _ in verify_column_lineage.CASES:
        result.append(("column-lineage", f"supported/{name}"))
    for name, _, _ in verify_column_lineage.REJECTED:
        result.append(("column-lineage", f"rejected/{name}"))
    for name in verify_column_lineage.RESOURCE:
        result.append(("column-lineage", f"resource/{name}"))

    result.extend(("cli", name) for name in CLI_SCENARIOS)
    result.extend(("adapter", name) for name in ADAPTER_SCENARIOS)
    return result


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()

    scenario_entries = entries()
    ids = [name for _, name in scenario_entries]
    duplicates = sorted({name for name in ids if ids.count(name) > 1})
    if duplicates:
        raise AssertionError(f"duplicate scenario IDs: {duplicates}")
    if len(scenario_entries) < 100:
        raise AssertionError(
            f"scenario inventory has {len(scenario_entries)} entries; expected at least 100"
        )

    counts: dict[str, int] = {}
    for category, _ in scenario_entries:
        counts[category] = counts.get(category, 0) + 1
    report = {
        "schema": "moonlineage.scenario-ledger.v1",
        "total": len(scenario_entries),
        "categories": counts,
        "scenarios": [
            {"category": category, "id": name}
            for category, name in scenario_entries
        ],
    }
    if args.json:
        print(json.dumps(report, indent=2))
    else:
        print(
            f"MoonLineage scenario ledger: {report['total']} unique scenarios "
            f"({', '.join(f'{key}={value}' for key, value in sorted(counts.items()))})"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
