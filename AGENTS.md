# Project Agent Guide

This repository contains MoonLineage, a MoonBit library and CLI.

## Validation

Run these commands before committing:

```bash
moon info
moon fmt
moon check --deny-warn
moon test
moon run cmd/main -- demo
moon run cmd/main -- validate examples/orders.ndjson
moon run cmd/main -- roundtrip compat/run-event.json _build/compat/run-event.roundtrip.json
python scripts/verify_openlineage.py compat/run-event.json _build/compat/run-event.roundtrip.json
```

## Design constraints

- Keep the event layer interoperable with OpenLineage.
- Keep the graph layer independent of schedulers, databases, and web clients.
- Preserve deterministic query ordering.
- Add tests for malformed events, cycles, duplicate events, and schema changes.
- Update the README and proposal when product scope changes.
