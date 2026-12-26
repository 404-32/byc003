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
- `snapshot-update` results containing more than 10,000 unique combined
  events; duplicate incoming events remain idempotent;
- a `snapshot` output path aliasing its NDJSON input;
- a `snapshot-update` output path aliasing its events input, or a base snapshot
  and events input referring to the same existing file;
- CLI snapshot files above 67,174,400 bytes (a 64 KiB margin over the 64 MiB
  event input cap for envelope fields and event separators);
- merged snapshot output above 67,174,400 bytes, rejected before replacing the
  destination;
- invalid nested events, with the failing array index in the diagnostic;
- a Run UUID reassigned to another job, with the conflicting `$.events[index]`
  and an explicit global run-identity diagnostic.

## CLI

```bash
moon run cmd/main -- snapshot examples/orders.ndjson _build/orders.snapshot.json
moon run cmd/main -- replay _build/orders.snapshot.json
moon run cmd/main -- --snapshot _build/orders.snapshot.json impact s3 raw/orders
moon run cmd/main -- snapshot-update _build/orders.snapshot.json examples/orders.ndjson _build/orders.updated.snapshot.json
```

The CLI writes each snapshot through a synced, uniquely named temporary file
created with exclusive create semantics, then same-directory atomic replacement.
When a Windows parent directory is near the legacy max-path boundary, staging
uses bounded 1-4 character exclusive candidate names that fit beside a short
destination basename and retry collisions without reusing the output name.
Both `snapshot` regeneration and `snapshot-update` acquire the same exclusive
advisory lock for the canonical destination directory before loading input or
base data; the lock file is opened read-only and may be read-only on disk. The
directory-level granularity ensures Windows/macOS case and Unicode aliases of
one output select the same lock, while unrelated directories remain parallel
through the 4,096-entry shard table. A full regeneration therefore cannot
interleave with an in-place update, and parallel updates are applied in
sequence without losing batches. `snapshot-update`
loads and verifies both inputs before writing, preserves the original
ingestion order, de-duplicates exact semantic duplicates, rejects cross-job Run
UUID conflicts, and never replaces
the destination when validation or the output budget fails. Snapshot updates
remain whole-file rewrites;
merging concurrent streams into a shared distinct destination from an
unchanged base, incremental database indexes, and snapshot compression remain
future work.
Using the base snapshot itself as the output path is supported as an atomic
in-place update; format-changing overwrites of the events input are rejected.
An abrupt process kill before the final rename can leave a staging file, but
does not truncate an existing snapshot destination.

`scripts/verify_snapshot_matrix.py` exercises 13 deterministic valid, duplicate,
corrupt, version-mismatched, truncated, excessively nested, and nested-invalid
snapshot cases in CI.
`scripts/verify_snapshot_budget.py` merges two 5,000-event inputs and proves an
oversized combined output is rejected without creating a destination file.
`scripts/verify_snapshot_workflow.py` generates six deterministic DAG/cyclic
graphs, splits and merges each event stream, then checks 36 independent
upstream/downstream query pairs plus merged status and event ordering.
