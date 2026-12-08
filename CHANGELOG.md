# Changelog

## Unreleased

- Add UTC-normalized event chronology with deterministic ingestion-order ties.
- Add per-run lifecycle tracking and multi-run job status queries.
- Prevent stale out-of-order events from regressing current job state.
- Preserve terminal lifecycle state across metadata-only OTHER events.
- Add the `status` CLI command and event-semantics documentation.
- Add regression tests for out-of-order completion, concurrent runs, timezone
  equivalence, tie-breaking, metadata events, ABORT, and FAIL.

## 0.2.2

- Enforce the MoonBit `1.0.0-rc1` compiler minimum in CI.
- Add an explicit release build to CI.
- Add end-to-end CLI verification for success output, validation failures,
  unknown commands, help, impact queries, and round trips.
- Make validation, round-trip, and impact failures return nonzero exit codes
  with diagnostics on stderr.
- Add an acceptance matrix mapped to the contest's nine final requirements.
- Make MoonLineage installation and source-build steps explicit in the README.

## 0.2.1

- Retain repeated RUNNING and OTHER events from the same run when their
  payloads differ.
- Preserve the difference between an absent SchemaField nullability and an
  explicit `false` value.
- Validate RunEvent timestamps as RFC 3339 calendar datetimes with timezone.
- Reject unsupported RunEvent and SchemaDatasetFacet versions explicitly.
- Add cross-target tests for the pure MoonBit core on wasm-gc and JS.
- Expand interoperability coverage to Run and Job extension properties.

## 0.2.0

- Pin compatibility to OpenLineage `2.0.2` and SchemaDatasetFacet `1.2.0`.
- Add required event and facet metadata validation.
- Preserve Run, Job, Dataset, Input, and Output facets.
- Add lossless RunEvent round-trip verification through official
  `openlineage-python 1.55.0`.

## 0.1.0

- Initial RunEvent parser, lineage graph, impact queries, and CLI.
