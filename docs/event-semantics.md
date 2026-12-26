# RunEvent chronology and job status

MoonLineage keeps event arrival order, event time, run identity, and derived
job state as separate facts.

## Ordering

- RFC 3339 event times are converted to UTC-normalized instants.
- Accepted `:60` leap seconds sort after `:59` and before the following minute,
  rather than collapsing onto the next minute and regressing lifecycle state.
- Standard validation accepts `:60` only when subtracting the explicit local
  UTC offset lands on `23:59:60 UTC` of a known positive IERS leap-second date.
  Ordinary minutes and unknown or future dates are rejected; a local offset
  representation of the same known UTC instant is accepted.
- Standard validation still accepts year `0000`; opt-in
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

### Known leap-second policy

MoonLineage keeps an explicit table of positive leap-second insertion dates:
`1972-06-30`, `1972-12-31`, `1973-12-31`, `1974-12-31`, `1975-12-31`,
`1976-12-31`, `1977-12-31`, `1978-12-31`, `1979-12-31`, `1981-06-30`,
`1982-06-30`, `1983-06-30`, `1985-06-30`, `1987-12-31`, `1989-12-31`,
`1990-12-31`, `1992-06-30`, `1993-06-30`, `1994-06-30`, `1995-12-31`,
`1997-06-30`, `1998-12-31`, `2005-12-31`, `2008-12-31`, `2012-06-30`,
`2015-06-30`, and `2016-12-31`.

This deterministic policy accepts historical IERS leap seconds and rejects
future guesses such as `2026-12-01T12:34:60Z`. When IERS announces a new leap
second, the parser and independent oracle tables must be updated together.
Negative leap seconds are not accepted because none have been scheduled.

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

Run UUIDs are compared case-insensitively per RFC 9562, so lowercase START and
uppercase COMPLETE events update the same run. Stored source events keep their
original spelling, and status reports retain the first observed spelling.
The UUID is also globally unique within a graph: once it belongs to Job A, a
later event that assigns the same canonical UUID to Job B is rejected without
recording the event or mutating either job. This prevents one run from being
silently split into an active run under one job and a completed run under
another. `apply_openlineage_event_checked` returns the conflict explicitly;
the compatibility `apply` method returns `false`.
Graph-level idempotency also compares RunEvent buckets, fingerprints, and exact
equality through a canonical UUID-case view: a semantically identical event
whose only difference is UUID letter case is counted once, while START,
RUNNING, COMPLETE, and OTHER remain distinct states.
The same canonical identity view covers UUID references inside standard
`ParentRunFacet` (`run.runId`, `root.run.runId`),
`JobDependenciesRunFacet` (`upstream[].run.runId`,
`downstream[].run.runId`), and `LineageFacet` (`runId` on entries and inputs)
across RunEvent, JobEvent, and DatasetEvent facets, including standard
forwarded facets. Custom-facet values remain opaque and case-sensitive. Stored
source events retain the original UUID spelling for lossless snapshots.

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
