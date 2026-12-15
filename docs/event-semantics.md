# RunEvent chronology and job status

MoonLineage keeps event arrival order, event time, run identity, and derived
job state as separate facts.

## Ordering

- RFC 3339 event times are converted to UTC-normalized instants.
- A newly ingested event updates a run only when its event time is later.
- Equal instants use later ingestion order as the deterministic tiebreaker.
- An older event may remain in the event history without regressing current
  state.

## Lifecycle mapping

| RunEvent state | Derived lifecycle |
| --- | --- |
| START, RUNNING | Active |
| COMPLETE | Succeeded |
| ABORT | Aborted |
| FAIL | Failed |
| OTHER | Does not replace the previous lifecycle state |

## Multiple runs

Each run keeps its own latest event and lifecycle state. A job's current status
is the status of its most recent run by event time, then ingestion order.
`active_runs` counts all runs for the same job that remain active. This prevents
an unrelated or stale run from being presented as the current condition.

The CLI exposes this through:

```bash
moon run cmd/main -- status examples/orders.ndjson orders clean
```

## Static job definitions

A `JobEvent` can define a job and its static inputs/outputs without creating a
run. For such a known job, status reports lifecycle `unknown`, zero active
runs, and no current run. Status returns `None` only when the job identity is
absent from the graph; MoonLineage never invents a run from static metadata.
