# MoonLineage

MoonLineage is an OpenLineage-compatible data lineage graph and change-impact
analysis library written primarily in MoonBit.

See [README.md](README.md) for the project overview, usage, and roadmap.

```bash
moon check
moon test
moon run cmd/main
moon run cmd/main -- impact examples/orders.ndjson s3 raw/orders
moon run cmd/main -- report examples/orders.ndjson _build/orders-impact.html s3 raw/orders
moon run cmd/main -- --snapshot _build/orders.snapshot.json report _build/orders-from-snapshot.html s3 raw/orders
```
