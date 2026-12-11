# Graph query semantics

MoonLineage treats every job as a directed relation from its input datasets to
its output datasets. Dataset traversal follows those relations and terminates
on cycles by tracking visited dataset identities.

## Downstream impact

For a changed dataset `D`:

1. A downstream dataset is reachable when it is produced by a job that consumes
   `D` or another reachable dataset.
2. A downstream job is affected only when at least one of its inputs is `D` or
   another reachable dataset.

A job is not affected merely because it produces the same dataset as an
affected job from an unrelated source. This prevents false alarms in
multi-producer datasets.

```bash
moon run cmd/main -- impact examples/orders.ndjson s3 raw/orders
```

## Upstream ancestry

For a target dataset `D`:

1. An upstream dataset is reachable when it is consumed by a job that produces
   `D` or another reachable dataset.
2. An upstream job is relevant only when at least one of its outputs is `D` or
   another reachable dataset.

A sibling job that consumes the same upstream data but does not contribute to
the target is excluded.

```bash
moon run cmd/main -- upstream examples/orders.ndjson ml fraud-model-v3
```

## Ordering and cycles

Results follow deterministic job insertion order and contain each qualified
dataset or job at most once. Cycles are valid lineage loops and do not hang
queries: a dataset is visited at most once per query.

## Independent verification

`scripts/verify_graph_oracle.py` generates deterministic DAG and cyclic graphs,
computes reachability independently in Python, invokes the public CLI, and
compares upstream/downstream datasets and jobs. Run:

```bash
python scripts/verify_graph_oracle.py
```

The oracle does not import MoonBit code or reproduce its queue implementation.

## Limitations

- Queries operate on the in-memory graph loaded from the supplied event file.
- Result ordering is deterministic for a fixed event order, not a promise of
  lexical sorting.
- Dataset identity is namespace plus name, not physical file content.
