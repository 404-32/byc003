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
      +--> compatibility policy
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
Downstream jobs are matched by their inputs and upstream jobs by their outputs;
the opposite edge direction is never used because it creates false positives
for sibling branches and unrelated producers of the same dataset.

### Change analysis

`diff_schema` compares bounded field snapshots and reports additions, removals,
type changes, and nullability changes. `schema_compatibility_report` adds a
stable severity policy and machine-readable JSON representation without parsing
presentation strings or inferring SQL semantics.

### Column lineage

The bounded SQL parser tokenizes only documented identifiers and punctuation,
then compiles direct projections into source-column references. It resolves
table aliases, supports one equality-based `INNER JOIN`, and combines matching
`UNION ALL` outputs. Any construct outside that grammar becomes an error; the
parser never emits a partial lineage map.

### CLI layer

The CLI accepts newline-delimited OpenLineage events and exposes validation,
round-trip, impact, status, snapshot, replay, and schema-check workflows. It has
no dashboard or database dependency, making it useful in CI and local
development.

## Design boundaries

- No scheduler or execution engine.
- No direct database or object-store I/O.
- No hidden global state.
- Only the six RunEvent states defined by the OpenLineage schema are accepted.
- Unknown Facet payloads are preserved, but only SchemaDatasetFacet fields are
  projected into typed query structures.
- Schema compatibility covers additions, removals, type changes, and explicit
  nullability changes; it does not infer source-language or SQL semantics.

## Planned extensions

- Broader custom-facet conformance suites.
- Column-level provenance.
- SARIF presentation for CI platforms.
- Adapters for MoonBit DataFrame, SQL, and Parquet packages.
