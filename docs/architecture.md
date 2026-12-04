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
Raw Run, Job, Dataset, input, and output facet containers are retained alongside
the typed Schema projection. `decode_run_event_text` validates required
OpenLineage `2.0.2` fields and facet metadata, producing actionable JSON-path
errors. `encode_run_event` preserves extension properties, empty containers,
and nested Schema metadata during round-trip output.

### Graph layer

`LineageGraph` stores normalized events, materialized jobs, and dataset IDs.
Applying an event is idempotent only when the complete event is a duplicate;
distinct RUNNING and OTHER payloads from the same run remain available. Graph
queries are breadth-first and use an explicit visited set, so cycles terminate.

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
- Only the six RunEvent states defined by the OpenLineage schema are accepted.
- DatasetEvent and JobEvent production is not implemented in this version.
- Unknown Facet payloads are preserved, but only SchemaDatasetFacet fields are
  projected into typed query structures.

## Planned extensions

- Persistent append-only snapshots.
- Broader OpenLineage event and custom-facet conformance suites.
- DatasetEvent and JobEvent support.
- Column-level provenance.
- Compatibility policy and SARIF/JSON output for CI.
- Adapters for MoonBit DataFrame, SQL, and Parquet packages.
