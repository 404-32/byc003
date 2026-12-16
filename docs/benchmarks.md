# Graph benchmark methodology

## Scope

`scripts/benchmark_graph.py` measures the complete release-mode CLI workflow:

1. process startup;
2. NDJSON file reading and OpenLineage parsing;
3. incremental graph construction;
4. transitive downstream or upstream dataset traversal;
5. affected-job analysis;
6. output formatting.

It does not claim to isolate a single algorithm or represent production-scale
performance. The default profile is `moon run --release`; pass `--debug` to
measure development builds separately. Process startup and host I/O are
intentionally included because they affect the deployed command-line workflow.

## Workload

The workload is a deterministic linear chain. A graph with `N` jobs has `N + 1`
datasets, every job has one input and one output, and querying `dataset-0`
reaches all `N` downstream datasets.

```bash
python scripts/benchmark_graph.py \
  --sizes 100,500,1000 \
  --repeat 3 \
  --output _build/graph-benchmark.json
```

The JSON report contains the profile, platform, processor, CPU count, Python
version, input sizes, individual wall-clock times, and separate
downstream/upstream medians. CI runs a 20-job smoke benchmark to verify the
harness; CI does not assert a timing threshold because runner hardware is
variable.

## Measured example

Measurement date: 2026-12-16 (UTC), Windows 11 `10.0.26300`, AMD64 Family 25
Model 97 Stepping 2, 32 logical processors, Python 3.12.14.

| Jobs | Datasets | Downstream results | Downstream median | Upstream median |
| ---: | ---: | ---: | ---: | ---: |
| 100 | 101 | 100 | 0.219 s | 0.212 s |
| 500 | 501 | 500 | 0.234 s | 0.229 s |
| 1000 | 1001 | 1000 | 0.253 s | 0.245 s |
| 5000 | 5001 | 5000 | 0.389 s | 0.342 s |

These numbers are observations from one machine, not a service-level guarantee.
The first three rows use three repetitions and report their median; the
5000-job row is one extended run. They should be regenerated on the target
deployment hardware when capacity decisions matter.
