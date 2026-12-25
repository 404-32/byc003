# MoonLineage CLI

The MoonBit executable package provides file-based validation, graph queries,
snapshots, schema gates, bounded column lineage, and offline HTML/SVG reports.

Run commands through the module CLI:

```bash
moon run cmd/main -- validate examples/orders.ndjson
moon run cmd/main -- impact examples/orders.ndjson s3 raw/orders
moon run cmd/main -- report examples/orders.ndjson _build/orders-impact.html s3 raw/orders
moon run cmd/main -- snapshot examples/orders.ndjson _build/orders.snapshot.json
moon run cmd/main -- --snapshot _build/orders.snapshot.json report \
  _build/orders-from-snapshot.html s3 raw/orders
```

## Exit codes

- `0`: successful command, including compatible schema changes and empty query results for known leaf datasets.
- `2`: invalid arguments, malformed or over-limit input, corrupt snapshot/report target, unknown job/dataset, unsafe path alias, or I/O failure.
- `3`: `schema-check` found a breaking schema change.

The CLI accepts OpenLineage RunEvent, DatasetEvent, and JobEvent NDJSON. It
limits input files to 64 MiB, event lines to 1 MiB of UTF-8 data, snapshots to
67,174,400 bytes, graphs to 10,000 events, and HTML report output to 8 MiB.
Snapshots and reports are staged atomically; names are escaped for both HTML
and visual control/Bidi safety. Plain CLI lists and HTML reports use the same
quoted `namespace="..." · name="..."` format so slash or delimiter combinations
cannot collapse distinct identities.

See the repository README for installation, adapter workflows, architecture,
compatibility, and release verification.
