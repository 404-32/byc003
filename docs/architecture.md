# Architecture

MoonLineage separates interoperability, lineage modeling, graph queries, and
command-line presentation.

```text
OpenLineage JSON
      |
      v
normalized events and schema facets
      |
      v
idempotent incremental graph
      |
      +--> upstream / downstream traversal
      +--> affected jobs
      +--> schema changes
      |
      v
CLI validation and impact reports
```

## Layers

### Event layer

`LineageEvent`, `DatasetRef`, and `SchemaField` form the normalized model.
`decode_run_event_text` validates required OpenLineage fields and produces
actionable JSON-path errors. `encode_run_event` provides round-trip output.

### Graph layer

`LineageGraph` stores normalized events, materialized jobs, and dataset IDs.
Applying an event is idempotent by run, state, and job signature. Graph queries
are breadth-first and use an explicit visited set, so cycles terminate.

### Change analysis

`diff_schema` compares bounded field snapshots and reports additions, removals,
type changes, and nullability changes. Future compatibility policies build on
this deterministic representation rather than parsing presentation strings.

### CLI layer

The CLI accepts newline-delimited RunEvents, validates each event, and exposes
demo and impact commands. It has no dashboard or database dependency, making it
useful in CI and local development.

## Design boundaries

- No scheduler or execution engine.
- No direct database or object-store I/O.
- No hidden global state.
- Unknown run-state values are preserved instead of silently discarded.
- The initial implementation only models output schema facets.

## Planned extensions

- Persistent append-only snapshots.
- OpenLineage event-type and custom-facet conformance suites.
- Column-level provenance.
- Compatibility policy and SARIF/JSON output for CI.
- Adapters for MoonBit DataFrame, SQL, and Parquet packages.
