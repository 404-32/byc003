# RunEvent chronology and job status

MoonLineage keeps event arrival order, event time, run identity, and derived
job state as separate facts.

## Ordering

- RFC 3339 event times are converted to UTC-normalized instants.
- Accepted `:60` leap seconds sort after `:59` and before the following minute,
  rather than collapsing onto the next minute and regressing lifecycle state.
- Standard validation accepts `:60` and year `0000`; opt-in
  `--consumer-compatible` validation rejects those two forms because the
  pinned `openlineage-python 1.55.0` `datetime` parser cannot represent them.
- A run keeps two independent cursors: its latest event of any type, and its
  latest lifecycle-bearing event (`START`, `RUNNING`, `COMPLETE`, `ABORT`, or
  `FAIL`).
- An event updates the latest-event cursor only when its event time is later.
  Equal instants use later ingestion order as the deterministic tiebreaker.
- A non-OTHER event updates the lifecycle cursor when it is later than the
  previous lifecycle-bearing event, even if a newer OTHER event is already the
  run's latest event.
- Older lifecycle events cannot regress lifecycle state, while an older
  lifecycle event arriving after a newer OTHER still establishes the correct
  lifecycle when no newer lifecycle event exists.

## Lifecycle mapping

| RunEvent state | Derived lifecycle |
| --- | --- |
| START, RUNNING | Active |
| COMPLETE | Succeeded |
| ABORT | Aborted |
| FAIL | Failed |
| OTHER | Does not replace the previous lifecycle state |

For example, if `OTHER` at `10:05Z` is ingested before `COMPLETE` at `10:00Z`,
the latest event remains `OTHER` at `10:05Z`, while the lifecycle becomes
`succeeded` and `active_runs` becomes `0`. The two facts are intentionally
reported separately.

## Multiple runs

Each run keeps its own latest event and lifecycle state. A job's current status
is the status of its most recent run by event time, then ingestion order.
`active_runs` counts all runs for the same job that remain active. This prevents
an unrelated or stale run from being presented as the current condition.

The CLI exposes this through:

```bash
moon run cmd/main -- status examples/orders.ndjson orders clean
moon run cmd/main -- status-json examples/orders.ndjson orders clean
```

`status-json` uses schema `moonlineage.job-status.v1` and reports null for
current-run/event fields when a known job has only static metadata.

## Static job definitions

A `JobEvent` can define a job and its static inputs/outputs without creating a
run. For such a known job, status reports lifecycle `unknown`, zero active
runs, and no current run. Status returns `None` only when the job identity is
absent from the graph; MoonLineage never invents a run from static metadata.
