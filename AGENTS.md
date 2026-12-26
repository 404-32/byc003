# Project Agent Guide

This repository contains MoonLineage, a MoonBit library and CLI.

## Validation

Run these commands before committing:

```bash
moon info
moon fmt
moon build --release --deny-warn
moon check --deny-warn
moon test
python scripts/verify_package_archive.py
moon run cmd/main -- demo
moon run cmd/main -- validate examples/orders.ndjson
moon run cmd/main -- roundtrip compat/run-event.json _build/compat/run-event.roundtrip.json
python scripts/check_toolchain.py
python scripts/verify_cli.py
python scripts/verify_input_matrix.py
python scripts/verify_snapshot_budget.py
python scripts/verify_snapshot_workflow.py
python scripts/verify_dedup_scale.py
python scripts/verify_decimal_scale.py
python scripts/verify_graph_ingest_scale.py
python scripts/verify_report_scale.py
python scripts/verify_report_budget_oracle.py
python scripts/verify_graph_run_scale.py
python scripts/verify_schema_scale.py
python scripts/verify_column_scale.py
python scripts/verify_scenario_ledger.py
python scripts/verify_openlineage.py compat/run-event.json _build/compat/run-event.roundtrip.json
python scripts/verify_openlineage_variants.py compat _build/compat
python scripts/verify_column_lineage.py
python scripts/verify_moonframe_adapter.py
python scripts/verify_moonframe_adapter_module.py
```

## Design constraints

- Keep the event layer interoperable with OpenLineage.
- Keep the graph layer independent of schedulers, databases, and web clients.
- Preserve deterministic query ordering.
- Add tests for malformed events, cycles, duplicate events, and schema changes.
- Update the README and proposal when product scope changes.
