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
facets, extensions, numeric literal spellings, and query results. Snapshot
text is compact JSON rather than indentation-expanded JSON so a near-limit
event stream does not expand beyond the replay file budget.

Public event and dataset constructors detach mutable input arrays and facet
maps, and encoding/snapshot calls deep-copy nested JSON. Mutating the original
constructor arguments or a returned JSON tree therefore cannot alter events
already stored in a graph. Parsed-JSON decoders apply the same detachment to
caller-owned facet and extension values.

## Failure behavior

Replay rejects:

- malformed JSON or duplicate JSON keys;
- unknown snapshot schema versions;
- unsupported OpenLineage versions;
- missing or non-array event collections;
- text JSON nesting deeper than 258 object/array levels before parsing. The
  snapshot envelope contributes one root object and one `events` array, so
  this preserves every accepted event up to the normal 256-level event limit;
- CLI snapshots containing more than 10,000 events;
- CLI snapshot files above 67,174,400 bytes (a 64 KiB margin over the 64 MiB
  event input cap for envelope fields and event separators);
- invalid nested events, with the failing array index in the diagnostic.

## CLI

```bash
moon run cmd/main -- snapshot examples/orders.ndjson _build/orders.snapshot.json
moon run cmd/main -- replay _build/orders.snapshot.json
```

The CLI writes each snapshot through a synced, uniquely named temporary file
created with exclusive create semantics, then same-directory atomic replacement.
Snapshots provide whole-file replacement; incremental storage, concurrent
writers merging, and snapshot compression remain future work.

`scripts/verify_snapshot_matrix.py` exercises 13 deterministic valid, duplicate,
corrupt, version-mismatched, truncated, excessively nested, and nested-invalid
snapshot cases in CI.
