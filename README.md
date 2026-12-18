# MoonLineage

MoonLineage is an OpenLineage-compatible data lineage graph and change-impact
analysis library written primarily in MoonBit.

It turns lineage events emitted by data jobs into an incrementally maintained
graph, then answers practical governance questions:

- Which datasets are downstream of a changed source?
- Which jobs, reports, feature sets, or models are affected?
- What schema fields were added, removed, or changed?
- Can the same lineage data be consumed by existing OpenLineage tooling?

MoonLineage is not a data file parser or a dashboard. It is reusable
infrastructure for MoonBit data applications, pipeline tools, and CI gates.

## Status

OpenLineage compatibility candidate, implemented and tested with MoonBit
`0.1.20261126` and `moonc v1.0.0-rc1`.

The core suite has 107 meaningful tests on the default target, Wasm GC, JS, and
native targets. The formal scenario ledger contains 253 de-duplicated
executable scenarios.
Routine progress is still reported separately from maturity parity until
feature-free audits and final cross-platform review are complete.

Interoperability baseline:

- OpenLineage core schema `2.0.2`
- `SchemaDatasetFacet` `1.2.0`
- `openlineage-python` `1.55.0`

The current foundation includes:

- Normalized OpenLineage RunEvent, DatasetEvent, and JobEvent models.
- Required `schemaURL` and facet metadata validation.
- Run, Job, Dataset, Input Dataset, and Output Dataset facet preservation.
- Dataset schema facet support, including nested field metadata.
- Unknown extension properties are preserved instead of silently dropped.
- All standard RunEvent states: START, RUNNING, COMPLETE, ABORT, FAIL, OTHER.
- Idempotent ingestion for RunEvent, DatasetEvent, and JobEvent duplicates.
- Repeated RUNNING/OTHER events are retained unless the complete payload is a
  duplicate.
- Incremental job and dataset graph.
- Direct and transitive upstream/downstream queries.
- Indexed job/run/dataset lookups and ordered graph adjacency for larger graphs.
- Direction-safe affected-job analysis.
- Independent oracles for graph traversal, chronology, schema compatibility,
  wide-schema scale, generated supported SQL, snapshots, and graph stress.
- UTC-normalized event chronology and deterministic multi-run job status.
- Compact versioned graph snapshots with preserved numeric literals,
  deterministic replay, and corruption rejection.
- CLI round-trip and snapshot outputs are written with a synced temporary file
  and atomic replacement, preventing interrupted writes from truncating the
  previously valid output.
- Deterministic schema diff.
- Hash-indexed schema duplicate detection, metadata-preserving round trips, and
  recursive compatibility diffs for wide schemas within the 1 MiB line bound.
- Machine-readable schema compatibility reports for field additions, removals,
  type changes, and nullability changes.
- Bounded SQL column lineage for direct projections, aliases, `UNION ALL`, and
  multiple equality-based `INNER JOIN`s, with explicit rejection of unsupported
  constructs.
- A runnable MoonFrame adapter that reads CSV, writes and reopens Parquet, and
  emits schema-aware START/COMPLETE OpenLineage events with optional explicit
  run metadata.
- Strict URI syntax checks for producers and facet metadata, byte-accurate
  input line limits, and bounded snapshot replay.
- Lossless `_deleted` facet handling without treating a deleted schema facet as
  a set of active fields.
- Pre-parse JSON nesting limits (256 levels for events/schemas, 258 for the
  snapshot envelope) with controlled diagnostics instead of runtime stack
  overflow while preserving maximum-depth accepted events.
- Accurate status for static JobEvent definitions: a known job with no run is
  reported as `unknown` with zero active runs instead of "job not found".
- A CLI that validates NDJSON event files, reports impact, checks job status,
  snapshots and replays graphs, and gates schema changes.
- Machine-readable `impact-json`, `upstream-json`, and `status-json` reports
  with separate namespace/name identities for automation.
- Machine-readable `validate-json` reports separating input events from
  accepted, de-duplicated RunEvents.

## Installation

MoonLineage requires MoonBit `moonc >= 1.0.0-rc1`.

Install the published package:

```bash
moon add 404-32/moonlineage@0.18.8
```

Build from source:

```bash
git clone https://github.com/404-32/byc003.git
cd byc003
moon build --release --deny-warn
```

## Quick start

```bash
moon check
moon test
moon run cmd/main
```

Run a realistic impact query:

```bash
moon run cmd/main -- validate examples/orders.ndjson
moon run cmd/main -- validate-json examples/orders.ndjson
moon run cmd/main -- impact examples/orders.ndjson s3 raw/orders
moon run cmd/main -- impact-json examples/orders.ndjson s3 raw/orders
moon run cmd/main -- upstream examples/orders.ndjson ml fraud-model-v3
moon run cmd/main -- upstream-json examples/orders.ndjson ml fraud-model-v3
moon run cmd/main -- status examples/orders.ndjson orders clean
moon run cmd/main -- status-json examples/orders.ndjson orders clean
moon run cmd/main -- roundtrip compat/run-event.json _build/run-event.roundtrip.json
moon run cmd/main -- roundtrip compat/dataset-event.json _build/dataset-event.json
moon run cmd/main -- roundtrip compat/job-event.json _build/job-event.json
moon run cmd/main -- snapshot examples/orders.ndjson _build/orders.snapshot.json
moon run cmd/main -- replay _build/orders.snapshot.json
moon run cmd/main -- schema-check compat/schema-before.json compat/schema-compatible-after.json
moon run cmd/main -- column-lineage examples/column-lineage.sql
```

Run the MoonFrame CSV-to-Parquet adapter:

```bash
cd examples/moonframe-adapter
moon test
moon run cmd/main -- \
  data/orders.csv \
  _build/orders.parquet \
  _build/orders.events.ndjson
```

Append `[run-id start-time complete-time]` to record a real scheduler run
identity and RFC 3339 timestamps instead of the reproducible defaults.

Expected impact from the included example:

```text
Downstream impact: 3
  - s3/curated/orders
  - warehouse/ml/orders_features
  - ml/fraud-model-v3
Affected jobs: 3
  - orders/clean
  - ml/build_features
  - ml/train
```

## Library example

```moonbit
let event = match @moonlineage.decode_run_event_text(json_text) {
  Ok(value) => value
  Err(error) => fail(error)
}
```

After collecting events:

```moonbit
let graph = @moonlineage.LineageGraph::new()
ignore(graph.apply(event))
let downstream = graph.downstream_datasets(
  @moonlineage.DatasetId::new("s3", "raw/orders"),
)
```

## Input format

The CLI accepts one RunEvent, DatasetEvent, or JobEvent JSON object per line:

```json
{
  "eventType": "COMPLETE",
  "eventTime": "2026-12-03T08:05:00Z",
  "producer": "https://github.com/404-32/byc003",
  "schemaURL": "https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent",
  "run": { "runId": "11111111-1111-4111-8111-111111111111" },
  "job": { "namespace": "orders", "name": "clean" },
  "inputs": [{ "namespace": "s3", "name": "raw/orders" }],
  "outputs": [{ "namespace": "s3", "name": "curated/orders" }]
}
```

Empty files and files containing only whitespace are rejected so a
misconfigured producer cannot appear to succeed with zero events.

Optional output schema facets use the OpenLineage schema shape:

```json
{
  "facets": {
    "schema": {
      "_producer": "https://github.com/404-32/byc003",
      "_schemaURL": "https://openlineage.io/spec/facets/1-2-0/SchemaDatasetFacet.json#/$defs/SchemaDatasetFacet",
      "fields": [
        { "name": "id", "type": "LONG", "nullable": false },
        { "name": "amount", "type": "DECIMAL", "nullable": false }
      ]
    }
  }
}
```

## Development roadmap

Both numerical maturity thresholds are already exceeded. The remaining contest
work is adversarial hardening, three consecutive feature-free audit rounds,
and final Windows/Linux release evidence review.

Independent graph, chronology, schema, generated-SQL, snapshot, and stress
oracles plus a reproducible release-mode benchmark now exist in CI and
`scripts/`.

## Known limitations

- Runtime graph state is in memory; versioned snapshot persistence and replay
  are available, but there is no incremental database store yet.
- In-memory indexes cover event/job/run/dataset lookup and ordered graph
  adjacency, but there is no persistent index beyond whole-file snapshots.
  The reproducible benchmark covers up to 5,000 jobs on one host and is not a
  production SLA.
- CLI event/schema inputs must be regular files and are limited to 64 MiB,
  checked before reading; snapshot replay allows 67,174,400 bytes (64 MiB plus
  a 64 KiB envelope/separator margin). The entire accepted input currently
  resides in memory.
- Individual event lines are limited to 1 MiB of UTF-8 data and NDJSON input is
  limited to 10,000 events; both limits are enforced before parsing the
  offending item. CLI snapshot replay enforces the same 10,000-event limit.
- Producer and facet metadata accept ASCII RFC 3986 URIs, not arbitrary
  colon-containing text or non-ASCII IRIs.
- JSON text inputs are limited to 256 nested object/array levels; snapshot text
  allows 258 levels because its root object and `events` array wrap each event.
  Programmatic `Json` values passed directly to library decode APIs are outside
  this text preflight.
- Schema compatibility operates on OpenLineage field metadata. It does not infer
  SQL semantics, default values, or downstream consumer-specific behavior.
- Column lineage accepts only the documented direct-reference subset. CTEs,
  subqueries, functions, window expressions, `SELECT *`, and non-inner joins
  fail explicitly instead of returning partial lineage. SQL text is limited
  to 1 MiB before tokenization.
- The pure core is tested on wasm, wasm-gc, JS, and native. Native builds
  require a platform C compiler (MSVC on Windows; GCC/Clang on Unix-like
  systems). The file-based CLI uses MoonBit async filesystem APIs and targets
  wasm/native.
- MoonFrame's Parquet writer targets the destination directly. The adapter's
  lineage event file is atomically replaced, but the Parquet artifact is not
  transactionally committed with the event file.

## Project documents

- [Initial-review proposal](docs/proposal.md)
- [Architecture](docs/architecture.md)
- [OpenLineage compatibility](docs/openlineage-compatibility.md)
- [Event chronology semantics](docs/event-semantics.md)
- [Graph query semantics](docs/graph-queries.md)
- [Benchmark methodology](docs/benchmarks.md)
- [Release verification](docs/releases.md)
- [Snapshot and replay](docs/snapshots.md)
- [Schema compatibility policy](docs/schema-compatibility.md)
- [Bounded column lineage](docs/column-lineage.md)
- [MoonFrame adapter](docs/moonframe-adapter.md)
- [Acceptance matrix](docs/ACCEPTANCE.md)

## Interoperability verification

The conformance fixture is validated in both directions:

```bash
python -m pip install -r compat/requirements.txt
mkdir -p _build/compat
moon run cmd/main -- roundtrip compat/run-event.json _build/compat/run-event.roundtrip.json
python scripts/verify_openlineage.py compat/run-event.json _build/compat/run-event.roundtrip.json
```

The verifier requires:

1. Input and output to pass the official OpenLineage `2.0.2` JSON Schema.
2. The output to reconstruct successfully through `openlineage-python 1.55.0`.
3. Input and MoonLineage output to be semantically identical JSON.

## Originality and licensing

MoonLineage is an original MoonBit implementation built against the public
OpenLineage event specification. It does not vendor or translate the reference
implementation. The project is licensed under Apache-2.0.
