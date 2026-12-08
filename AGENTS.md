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
moon run cmd/main -- demo
moon run cmd/main -- validate examples/orders.ndjson
moon run cmd/main -- roundtrip compat/run-event.json _build/compat/run-event.roundtrip.json
python scripts/check_toolchain.py
python scripts/verify_cli.py
python scripts/verify_openlineage.py compat/run-event.json _build/compat/run-event.roundtrip.json
```

## Design constraints

- Keep the event layer interoperable with OpenLineage.
- Keep the graph layer independent of schedulers, databases, and web clients.
- Preserve deterministic query ordering.
- Add tests for malformed events, cycles, duplicate events, and schema changes.
- Update the README and proposal when product scope changes.

## Nightly development

- Read `docs/ROADMAP.md` before choosing work.
- Complete one bounded milestone or correctness fix per nightly run.
- Never document a feature before its code, tests, and runnable example exist.
- Separate event time, ingestion order, and latest known state; never present
  stale or out-of-order evidence as the current condition.
- Use an isolated worktree and `nightly/YYYY-MM-DD` branch when the user
  working tree is dirty.
- Run all gates in `docs/ROADMAP.md`. Do not commit or push if any gate fails.
- Mooncakes release and `main` changes require explicit authorization.
