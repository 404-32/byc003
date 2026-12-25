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
moon run cmd/main -- impact-json examples/orders.ndjson s3 raw/orders
```

Machine-readable reports use schema `moonlineage.impact-report.v1` with a
`direction`, structured `target` object, and ordered `datasets` and `jobs`
arrays. Each identity carries separate `namespace` and `name` strings.
Human-readable `impact`, `upstream`, `status`, demo, and diagnostic output uses
the same quoted `namespace="..." · name="..."` form as HTML reports so a slash
inside either component cannot collapse two identities.
The CLI requires the target dataset to exist in the loaded graph; a mistyped or
unknown target exits with status `2` and no partial stdout instead of appearing
to succeed with an empty impact report. A known leaf dataset still returns a
successful empty report. Library callers can make the same distinction with
the O(1) `LineageGraph::contains_dataset` method; direct traversal methods keep
their empty-result behavior for unknown identities.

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
moon run cmd/main -- upstream-json examples/orders.ndjson ml fraud-model-v3
```

## Ordering and cycles

Results follow deterministic job insertion order and contain each dataset or
job at most once. Edges added by later events for an existing job are inserted
according to the job's original index. Cycles and self-loops are valid lineage
loops and do not hang queries: a dataset is visited at most once per query.

## Independent verification

`scripts/verify_graph_oracle.py` generates deterministic DAG and cyclic graphs
including self-loops, computes ordered reachability independently in Python,
invokes the public CLI, and compares upstream/downstream datasets and jobs.
Run:

```bash
python scripts/verify_graph_oracle.py
python scripts/verify_graph_stress.py
```

The oracle does not import MoonBit code. The run-scale guard also builds 10,000
unique runs for one job and verifies current-run selection plus active-run
count, while the ingestion scale suite checks 10,000 jobs sharing one input
dataset. The stress suite additionally checks a
deterministic 800-job layered graph and 120-node ring; timing is recorded as an
observation without asserting a hardware-dependent threshold.

## Limitations

- Queries operate on the in-memory graph loaded from the supplied event file.
- Result ordering is deterministic for a fixed event order, not a promise of
  lexical sorting.
- Dataset identity is namespace plus name, not physical file content.
