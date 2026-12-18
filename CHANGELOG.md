# Changelog

## 0.18.8

- Fix snapshot self-roundtrip at combined scale limits. A valid 16.7 MB,
  10,000-event NDJSON file produced an indented 80.9 MB snapshot, which the
  replay file-size guard then rejected.
- Emit compact snapshot JSON instead of indentation-expanded JSON, preserve
  every parsed numeric literal spelling through `preserve_number_repr`, and
  allow a 64 KiB envelope/separator margin above the 64 MiB event input cap.
- Add compact-budget, numeric-literal preservation, and oversized-snapshot
  regressions. The core suite now has 107 tests and the formal ledger contains
  253 executable scenarios.

## 0.18.7

- Fix snapshot replay rejecting a maximum-depth event accepted by the normal
  decoder. The snapshot envelope adds one root object and one `events` array,
  so a 256-level event produced a 258-level snapshot that the old 256-level
  snapshot preflight rejected.
- Add `MAX_SNAPSHOT_JSON_NESTING_DEPTH = 258` and a dedicated snapshot nesting
  preflight shared by the library and CLI. Normal event/schema text stays
  bounded at 256 levels.
- Add library and CLI regressions for snapshotting and replaying a 256-level
  event, plus a 259-level snapshot rejection boundary. The core suite now has
  106 tests and the formal ledger contains 251 executable scenarios.

## 0.18.6

- Add repository-wide `.gitattributes` line-ending policy (`* text=auto
  eol=lf`) so Windows checkouts, shell/Python scripts, and Linux CI share the
  same LF content and future commits do not emit mixed line-ending warnings.

## 0.18.5

- Fix public-API aliasing: mutable input/output arrays and facet maps passed to
  event and dataset constructors could be mutated after graph ingestion,
  changing snapshot output while materialized graph indexes retained the old
  state. Public constructors now detach those inputs.
- Detach caller-owned facet and extension JSON passed to the parsed-JSON
  decoders as well as the text entry points.
- Deep-copy nested JSON in encoded and snapshot results so callers cannot
  mutate internal event facets or extensions through a returned JSON tree.
- Add two core regression tests (105 total) covering constructor input
  mutation, parsed-JSON decoder mutation, nested facet mutation, and
  returned-JSON mutation.

## 0.18.4

- Fix a raw-line limit bypass: NDJSON line length was measured after trimming
  surrounding whitespace, so a line above 1 MiB containing one small valid
  event could pass. Byte limits now apply to the original line, matching the
  documented 1 MiB boundary; the CR in a CRLF terminator does not count.
- Add a whitespace-padded line regression to the input matrix. Expand the
  exact-line checks to both LF and CRLF. Expand the formal ledger to 250
  unique executable scenarios.

## 0.18.3

- Close a verification gap: the MoonFrame adapter documentation claimed native
  module tests when a platform C compiler is available, but the automated
  module verifier only ran the default target.
- Run the nested adapter module's three tests and one full CSV-to-Parquet
  CLI workflow on the native target in Windows/Linux CI in addition to the
  default target, and expand the formal ledger to 249 unique executable
  scenarios.

## 0.18.2

- Fix a MoonFrame adapter data-loss defect: when two not-yet-created output
  paths referred to the same file through `..`, parent-directory aliases, or
  ASCII case differences on Windows, the Parquet output could be overwritten
  by the lineage NDJSON file.
- Canonicalize destination identities through existing parents, fold case only
  on Windows, and preflight destination parent directories and file kinds
  before reading or writing data. Event-write errors now produce a clean exit
  code `2` diagnostic.
- Add end-to-end regressions for not-yet-created leaf aliases, Windows case
  aliases, missing event parents, and missing Parquet parents. Expand the
  formal ledger to 247 unique executable scenarios.

## 0.18.1

- Fix a scale defect in valid wide schemas: duplicate-field detection,
  round-trip field metadata lookup, and recursive compatibility diffing used
  quadratic scans. A 640 KiB event with 20,000 fields took about 16 seconds to
  round-trip locally and now completes in well under one second.
- Replace those scans with hash indexes while preserving deterministic output
  order, matching semantics for nested fields, and retained field metadata.
- Add `scripts/verify_schema_scale.py`: a 30,000-field fixture kept below the
  1 MiB event-line limit verifies release CLI validation, lossless round-trip,
  no-op compatibility, and clean duplicate rejection with a 20-second guard.
- Expand the formal ledger to 244 unique executable scenarios.

## 0.18.0

- Sync repository automation documentation with the user's 22:00-23:30 window:
  full 90-minute substantive runs with no early voluntary stop.
- Add `validate-json` with schema `moonlineage.validation-report.v1`. It reports
  accepted input events separately from deduplicated RunEvents, jobs, and
  datasets, and emits no partial JSON on invalid input.
- Add `MAX_COLUMN_LINEAGE_SQL_BYTES = 1 MiB` and reject oversized SQL before
  tokenization using UTF-8 byte counting, closing token/memory amplification
  through the 64 MiB file limit. The core suite now has 100+ tests (103 total).
- Validate optional `_producer`, `_schemaURL`, and `_deleted` metadata in bare
  `fields` and nested `facets.schema` shorthand inputs without breaking the
  metadata-free shorthand form.
- Switch the full input matrix and medium-scale stress verifier to release
  execution by default (with `--debug` retained for the input matrix). The
  51-case matrix drops from roughly six minutes to about 13 seconds locally.
- Extend the chronology oracle to compare both text and `status-json` outputs
  for all 41 scenarios, and add a 10,000-job linear graph to release-mode CI
  stress verification against the independent oracle.
- Expand the formal ledger to 241 unique executable scenarios.

## 0.17.0

- Audit finding: deeply nested JSON around 2,000 levels crashed the Wasm
  runtime with an uncaught RangeError. Add `MAX_JSON_NESTING_DEPTH = 256` and
  `validate_json_nesting`, and run the pre-parse guard for OpenLineage events,
  schema documents, snapshot replay, and CLI schema/snapshot loading.
- Add exact-depth boundary regressions: a valid 255/256-level structure is
  accepted while deeper Schema, event, and snapshot inputs exit with status 2
  and an actionable limit diagnostic.
- Extend Windows/Linux CI with native core tests and a native CLI demo; extend
  exact-version release consumption with 3 native public API tests while
  retaining all 13 installed CLI workflows.
- Harden MoonFrame adapter path collision checks with `realpath`, rejecting
  relative aliases such as `../data/orders.csv` that point at the CSV input
  before any output is written.
- Expand the core suite to 99 tests and the de-duplicated executable scenario
  ledger to 236 scenarios (13 adapter scenarios, 35 CLI scenarios, and 51
  input/resource scenarios).

## 0.16.0

- Track each run's latest event and lifecycle-bearing event independently, so
  an out-of-order START or COMPLETE arriving after a newer OTHER metadata event
  still establishes the correct lifecycle without rewriting the latest event.
- Fix proleptic Gregorian civil-day conversion for year 0000 leap day, with
  out-of-order chronology regressions and an independent 41-scenario
  chronology oracle covering random years, time zones, and fractional seconds.
- Replace linear graph lookups and deduplication scans with length-prefixed
  event/job/run/dataset indexes, sorted adjacency lists, and map-backed graph
  traversal. Preserve deterministic job insertion order, including late edges.
- Add machine-readable `impact-json`, `upstream-json`, and `status-json` CLI
  commands, public DatasetId/JobId namespace/name accessors, and a reusable
  `decode_schema_json` entry point that avoids parsing CLI schema files twice.
- Correct `validate` to report accepted input event count instead of the
  post-deduplication graph count, and build large `roundtrip` output with a
  StringBuilder instead of quadratic immutable-string concatenation.
- Create atomic-output temporary files exclusively before writing, so a name
  collision fails without truncating another writer's staging file.
- Escape C1 controls, Unicode line separators, and bidi formatting characters
  in human-readable CLI labels in addition to ASCII controls.
- Add independent schema (20), generated column-lineage (12), snapshot matrix
  (12), graph stress (4), and expanded chronology (41) oracles, plus ordered
  self-loop graph oracle checks. Expand the core suite to 98 tests and the
  de-duplicated executable scenario ledger to 231 scenarios.
- Make the reproducible graph benchmark default to release execution, record
  the selected profile, and retain `--debug` for local diagnostics.

## 0.15.0

- Make repeated DatasetEvent and JobEvent ingestion idempotent, so exact static
  event duplicates do not inflate snapshot history or replay counts.
- Return a defensive copy from `LineageGraph::source_events`; callers can no
  longer mutate internal snapshot state through the returned array.
- Report a JobEvent-only static job as known with `unknown` lifecycle, zero
  active runs, and no invented current run; unknown job IDs still return `None`.
- Enforce the 1 MiB CLI event-line limit using UTF-8 bytes before JSON parsing,
  with exact 1 MiB acceptance and multibyte rejection regressions.
- Apply the 10,000-event CLI limit to snapshot replay as well as NDJSON input,
  closing the snapshot replay bypass; exact 10,000-event acceptance and
  10,001-event rejection are both covered.
- Require regular files before applying the 64 MiB CLI and adapter input limit,
  with directory-input regressions that fail before reading or creating output.
- Escape control characters in human-readable CLI dataset/job labels so
  untrusted lineage names cannot inject terminal escapes or forge report lines.
- Validate producer and facet URIs against RFC 3986 scheme, character, and
  percent-escape rules. Strengthen the independent OpenLineage verifier so
  URI and RFC 3339 format guards cannot be silently disabled by missing
  optional `jsonschema` plugins.
- Reject SchemaDatasetFacet field `description` values that are not strings
  and `ordinal_position` values that are not finite integers.
- Validate JobFacet/DatasetFacet `_deleted` as boolean, keep deleted schema
  facets lossless without projecting stale fields as active, and reject deleted
  schemas in `decode_schema_text`/`schema-check` instead of inferring removals.
- Add explicit MoonFrame adapter run metadata arguments and fail before writing
  outputs on duplicate paths, invalid run IDs or timestamps, or inverted time
  ranges. Move run-metadata validation into the public adapter SDK so direct
  library callers also fail before reading or writing data. Pin the adapter
  example to the published MoonLineage `0.14.1`.
- Expand the core suite to 92 tests, the MoonFrame adapter module to 3 tests,
  and the de-duplicated executable scenario ledger to 136 scenarios.
- Strengthen exact-version release verification with a second public API test
  for static-event idempotency, static job status, and defensive source-event
  copies, plus execution of every documented installed CLI workflow from the
  freshly installed package archive.

## 0.14.1

- Add a formal scenario ledger derived from the actual verifier suites.
  De-duplicated inventory: 113 scenarios across CLI, malformed inputs,
  graph oracles, column lineage, and the MoonFrame adapter.

## 0.14.0

- Add sixteen core regressions covering every documented SQL rejection class
  and nested schema reordering, nullability, parent removal, and duplicate
  children. The core suite reaches the 80-test maturity threshold.

## 0.13.1

- Add full OpenLineage dataset fixtures and CLI exit-code checks for recursive
  nested schema type changes and additions.

## 0.13.0

- Extend bounded SQL lineage to multiple `INNER JOIN`s and `AND`-joined
  equality conditions, while still rejecting unknown aliases and unsupported
  join syntax.
- Add core and independent CLI scenarios for three-table joins and duplicate
  aliases across joins; the core suite now has 64 tests.

## 0.12.0

- Decode nested SchemaDatasetFacet fields into recursive `SchemaField`
  children while preserving their original metadata on round trips.
- Compare nested fields recursively with dotted paths such as
  `address.geo.lng`, reporting nested additions, removals, and type changes.
- Add nested compatibility regression tests; the core suite now has 62 tests.

## 0.11.1

- Add ten more core regression tests for self-loops, deterministic
  deduplication, schema reordering/additive policy, unknown runs, duplicate
  snapshot events, schema-bearing DatasetEvents, empty JobEvent arrays, and
  schemaURL family isolation. The core suite now has 60 tests.

## 0.11.0

- Add ten core regression tests covering absent nullability, static event
  graph updates, source/sink jobs without edges, unknown queries, duplicate
  snapshot keys, SQL semicolon bounds, and unsupported identifiers.
- Enforce a 1 MiB event/line limit and a 10,000-event CLI limit before parsing.
- Use timestamp-plus-random temporary names for atomic CLI and adapter output,
  with a concurrent multi-process snapshot regression.
- Upgrade GitHub Actions to checkout v5 and setup-python v6, restrict token
  permissions, cancel superseded runs, and enforce a 30-minute job timeout.

## 0.10.2

- Apply the Windows Git OpenSSL backend to exact release verification so fresh
  consumer installation does not depend on local registry cache.

## 0.10.1

- Align the accelerated four-increment, forty-minute, midnight schedule with
  its correct effective date of 2026-12-14.

## 0.10.0

- Add a schemaURL-first OpenLineage event-family dispatcher so malformed
  RunEvents do not fall back to JobEvent decoding and report misleading errors.
- Add an independent matrix of 34 malformed RunEvent cases plus one valid
  baseline, with field-specific exit-code and diagnostic checks.
- Write round-trip and snapshot outputs through a synced temporary file and
  atomic replacement, cleaning temporary files on failure.

## 0.9.1

- Retry the Windows MoonBit installer with explicit diagnostics and verify
  `moon.exe` before continuing CI.
- Resolve external MoonFrame dependencies through a retry-aware CI driver.
- Use Git OpenSSL only on Windows for the Mooncakes index and force UTF-8 CI
  output so ambiguous platform failures produce actionable annotations.

## 0.9.0

- Add a runnable MoonFrame `0.10.0` adapter for CSV input, column cleanup,
  Parquet output/reopen, and schema-aware START/COMPLETE lineage.
- Add MoonFrame success and missing-column failure tests.
- Validate adapter events against OpenLineage `2.0.2` and reconstruct the
  COMPLETE event through `openlineage-python 1.55.0`.
- Make the Windows MoonBit installer retry with explicit diagnostics before
  failing the CI job.

## 0.8.1

- Make exact-release verification discover every root MoonBit source file and
  the CLI sources automatically instead of relying on a stale fixed list.

## 0.8.0

- Add a bounded SQL column-lineage parser for direct references, aliases, one
  equality-based `INNER JOIN`, and matching `UNION ALL` branches.
- Reject CTEs, subqueries, functions, window expressions, star projection,
  ambiguous columns, duplicate outputs, and outer joins explicitly.
- Add `column-lineage`, a runnable SQL example, and CLI success/failure tests.

## 0.7.4

- Make malformed JSON, root-type, duplicate-key, date, UUID, schema-URL, array,
  event-state, mixed-family, and invalid UTF-8 cases permanent CI regressions.
- Measure upstream and downstream graph queries separately in the benchmark.

## 0.7.3

- Reject empty and whitespace-only event files instead of reporting a valid
  zero-event graph.
- Add a CLI regression test for silent empty-input success.

## 0.7.2

- Reject CLI input files above 64 MiB before reading them.
- Add a sparse 64 MiB boundary regression test with an actionable error.

## 0.7.1

- Add a reproducible release verifier that installs the exact Mooncakes version
  into a clean consumer and runs a public graph-query test.
- Compare critical installed source hashes with the clean Git checkout.

## 0.7.0

- Correct impact analysis so downstream jobs require an affected input; an
  unrelated job that only produces the same downstream dataset is excluded.
- Correct upstream analysis so jobs require an affected output; sibling
  consumers of a shared upstream dataset are excluded.
- Add the `upstream` CLI query for upstream datasets and producing jobs.
- Add an independent Python oracle with deterministic DAG and cyclic graphs.
- Add a reproducible end-to-end graph benchmark with hardware and size reporting.
- Add regression tests for multi-producer and sibling-branch false positives.

## 0.6.1

- Reject schema comparisons between different complete dataset identities
  instead of producing a misleading compatibility result.

## 0.6.0

- Add `moonlineage.schema-compatibility.v1` machine-readable reports.
- Classify additions, removals, type changes, and explicit nullability changes.
- Add the `schema-check` CLI command with exit code `3` for breaking changes.
- Reject duplicate schema fields and datasets without schema facets instead of
  treating unknown schema state as an empty schema.
- Add compatible, warning, breaking, malformed-input, and duplicate-field
  process-level regression tests.

## 0.5.0

- Add versioned graph snapshots containing accepted source events in order.
- Add deterministic replay across RunEvent, DatasetEvent, and JobEvent.
- Reject incompatible snapshot versions and invalid nested events with paths.
- Add CLI `snapshot` and `replay` workflows.
- Add replay equality, corruption, and process-level CLI regression tests.

## 0.4.1

- Correct the library example to handle `Result` explicitly.
- Verify the published package from a fresh external MoonBit consumer.

## 0.4.0

- Add lossless parsing and serialization for DatasetEvent and JobEvent.
- Enforce event-family-specific schema URLs and reject ambiguous payloads.
- Preserve event, job, and dataset extensions for all core event families.
- Apply static JobEvent inputs/outputs and DatasetEvent metadata to the graph.
- Add official-schema and `openlineage-python 1.55.0` verification for
  DatasetEvent and JobEvent.

## 0.3.0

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
