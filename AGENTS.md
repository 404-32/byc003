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
python scripts/verify_input_matrix.py
python scripts/verify_schema_scale.py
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

## Nightly development

- Treat `docs/ROADMAP.md` as a living hypothesis, not a ceiling or immutable
  checklist. Reassess the actual code, tests, CI, package state, upstream
  specification, and observed defects before choosing work.
- If another issue is more valuable or risky than the next roadmap item,
  change priority, add the new task, and record why. Remove or defer work that
  no longer supports the declared product and acceptance goals.
- Complete at least four independently verifiable increments per nightly run.
  Pair larger workflows with oracles, malformed-input suites, exact consumer
  checks, or released examples instead of counting documentation edits alone.
- Spend the full 22:00-23:30 window (at least ninety minutes) on substantive
  implementation, audit, or defect work
  unless the run is blocked by a user-workspace conflict or unavailable tooling.
- Never document a feature before its code, tests, and runnable example exist.
- Separate event time, ingestion order, and latest known state; never present
  stale or out-of-order evidence as the current condition.
- Before adding a feature, verify the real user workflow, inputs, outputs,
  deployment prerequisites, resource limits, and failure behavior.
- Prefer correcting a demonstrated defect over adding speculative features.
  Every nightly run must perform an adversarial audit and add at least one
  regression check for a plausible misuse or failure.
- Do not rely on private services, hidden setup, fabricated data, fake usage, or
  synthetic paths that cannot be reproduced by a clean consumer.
- Run all gates in `docs/ROADMAP.md`. Do not commit or push if any gate fails.
- Work directly in the current checkout on `main`; do not create nightly
  branches or managed worktrees.
- If the working tree contains user changes, stop without overwriting them.
- Begin immediately when the 22:00 Beijing heartbeat arrives. Unless explicitly
  stopped by the user or blocked, do not end the run early: keep advancing the
  highest-value real implementation, audit, tests, and verification through
  23:30 Beijing time, then stop no later than 23:30.
- After all gates pass, commit and push `main`, publish the exact Mooncakes
  version, and verify the registry release.
- Send a concise daily progress report after each successful nightly run,
  including the selected work, implemented changes, tests, commit/release, and
  any unfinished risks. Do not describe routine progress as maturity parity.
- Send an urgent notification whenever a required action is blocked or a
  material regression cannot be repaired within the run.

## December delivery deadline

- Reach the 80-test maturity threshold and finish feature development by
  2026-12-22.
- Use 2026-12-23 through 2026-12-30 for repeated independent review,
  regression tests, documentation audit, and defect fixes only.
- Keep 2026-12-31 for final release and submission.
