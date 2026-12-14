# MoonFrame CSV-to-Parquet adapter

## Purpose

`examples/moonframe-adapter` is a standalone MoonBit module that demonstrates a
real data-pipeline workflow using both MoonFrame and MoonLineage:

1. read source orders from CSV;
2. drop rows missing `order_id` or `amount`;
3. select the curated order columns;
4. write a Parquet dataset;
5. reopen that Parquet dataset and verify its shape;
6. emit START and COMPLETE OpenLineage RunEvents with schema facets.

MoonFrame is pinned to `0.10.0` in the standalone module. MoonLineage is consumed
as `404-32/moonlineage@0.8.1` by the adapter module so the example exercises a
public Mooncakes release rather than a source-path shortcut.

## Run

```bash
cd examples/moonframe-adapter
moon test
moon run cmd/main -- \
  data/orders.csv \
  _build/orders.parquet \
  _build/orders.events.ndjson
```

Expected summary:

```text
adapter: 4 input rows, 4 output rows, 4 columns
```

The adapter writes two NDJSON events with one shared run ID. COMPLETE contains
the input and output datasets; both datasets carry SchemaDatasetFacets built
from MoonFrame's schema.

## Verification

```bash
python scripts/verify_moonframe_adapter.py
```

The verifier checks the Parquet magic bytes, event order and shared run ID,
input/output schema fields, lossless event round trips, official OpenLineage
`2.0.2` validation, and reconstruction through `openlineage-python 1.55.0`.

The CLI rejects inputs above 64 MiB before MoonFrame reads them. Lineage event
files are written through a synced, uniquely named temporary file and replaced
atomically.

It also runs the adapter against a CSV missing `customer_id` and requires:

- exit code `2`;
- an actionable `customer_id` diagnostic;
- no lineage event file on failure.

## Dependencies and licensing

MoonFrame is Apache-2.0 and is resolved from Mooncakes; no source is vendored.
See `examples/moonframe-adapter/THIRD_PARTY_NOTICES.md`.
