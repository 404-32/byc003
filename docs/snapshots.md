# Snapshot and replay

MoonLineage snapshots are versioned JSON documents:

```json
{
  "schema": "moonlineage.snapshot.v1",
  "openlineageSpecVersion": "2.0.2",
  "events": []
}
```

The `events` array preserves accepted source events in ingestion order across
RunEvent, DatasetEvent, and JobEvent. Replaying applies those events to a new
graph in the same order, preserving chronology tie-breaking, static lineage,
facets, extensions, and query results.

## Failure behavior

Replay rejects:

- malformed JSON or duplicate JSON keys;
- unknown snapshot schema versions;
- unsupported OpenLineage versions;
- missing or non-array event collections;
- invalid nested events, with the failing array index in the diagnostic.

## CLI

```bash
moon run cmd/main -- snapshot examples/orders.ndjson _build/orders.snapshot.json
moon run cmd/main -- replay _build/orders.snapshot.json
```

Snapshots currently provide whole-file replacement. Atomic publication,
incremental storage, and snapshot compression remain future work.
