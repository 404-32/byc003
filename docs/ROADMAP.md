# MoonLineage Development Roadmap

This roadmap is a delivery contract, not a feature wish list. A milestone is
complete only when its code, tests, documentation, examples, and release
evidence all exist. Unimplemented work must remain explicitly marked as
planned.

The roadmap is also a living engineering hypothesis. The nightly agent must
reassess the repository, tests, CI, published package, pinned upstream
specification, reference projects, and any observed defects before selecting
work. New evidence may reorder, replace, add, or defer items. Material priority
changes must explain the evidence and effect on the December milestones rather
than blindly following this list.

## Quality bar

Accepted reference projects demonstrate the expected standard:

- one bounded user workflow at a time;
- independent oracles rather than tests that reproduce the implementation;
- actual consumer and malformed-input tests;
- explicit limits and failure semantics;
- Windows and Linux CI for every claimed environment;
- exact-version Mooncakes installation verification before release.
- a real deployment path without private services or undocumented setup;
- error correction before speculative feature expansion.

The nightly process must never use stale, out-of-order, or unrelated state as
evidence for a current diagnosis. This applies directly to lineage events:
run identity, event time, ingestion order, and latest observed state are
distinct facts.

## P0: Correctness and complete RunEvent lifecycle

### P0.1 Event chronology and job-state semantics

**Status:** complete; hardened in nightly/2026-12-16

Out-of-order START, RUNNING, COMPLETE, ABORT, FAIL, and OTHER events now use
UTC-normalized event time with ingestion order as a same-instant tiebreaker.
Job status selects the latest run deterministically, retains terminal lifecycle
state across metadata-only OTHER events, keeps the latest event cursor separate
from the lifecycle-bearing event cursor, and exposes the active-run count.
`scripts/verify_chronology_oracle.py` independently checks 41 deterministic
scenarios spanning time zones, random years including 0000, fractional-second
truncation, duplicate events, and out-of-order lifecycle delivery.

### P0.2 DatasetEvent and JobEvent

**Status:** complete

Parse, validate, preserve, and round-trip OpenLineage DatasetEvent and JobEvent
variants under the pinned schema version. Add official-schema fixtures and
`openlineage-python` consumer reconstruction.

### P0.3 Persistent graph snapshot and deterministic replay

**Status:** complete

Provide an explicitly versioned snapshot containing events and graph indexes.
Loading a snapshot then replaying the same events must produce deterministic
queries and must reject incompatible or corrupted snapshots.

## P1: User-visible governance workflows

### P1.1 Schema compatibility policy

**Status:** complete in nightly/2026-12-10

Produce machine-readable compatibility results for field additions, removals,
type changes, and nullability changes. A CLI example must demonstrate a CI gate
without claiming source-language or semantic SQL understanding.

The policy is exposed through `moonlineage.schema-compatibility.v1`, the
`schema-check` CLI command, OpenLineage dataset fixtures, and process-level
tests. Exit code `3` denotes a breaking change; malformed input uses exit code
`2`. `decode_schema_json` exposes the already-parsed JSON path, and
`scripts/verify_schema_oracle.py` independently checks 20 generated nested
schema transitions. `scripts/verify_schema_scale.py` runs a 30,000-field schema
within the 1 MiB event-line bound through validation, lossless round-trip,
no-op compatibility, and duplicate rejection with a timeout guard.

### P1.2 Bounded column-level lineage

**Status:** complete in nightly/2026-12-12

Support a documented SQL subset covering direct projections, aliases,
`UNION ALL`, and simple inner joins. Unsupported constructs must fail
explicitly instead of returning partial or fabricated lineage.

The parser supports direct column references, output aliases, table aliases via
`AS`, multiple equality-based `INNER JOIN`s with `AND`-joined conditions, and
`UNION ALL` branches with matching output names and positions. CTEs, subqueries,
functions, window expressions,
star projection, outer joins, and additional clauses fail with actionable
errors. The CLI and library return no partial report on failure.
`scripts/verify_column_oracle.py` independently generates 12 multi-join and
`UNION ALL` queries with expected ordered mappings. SQL text above 1 MiB is
rejected before tokenization, and oversized input has an independent CLI
resource regression.

### P1.3 MoonBit data-stack adapters

**Status:** complete in nightly/2026-12-13

Add runnable examples using a MoonBit DataFrame/Parquet/SQL project where a
stable API exists. Tests must verify emitted events through the same official
OpenLineage conformance path.

`examples/moonframe-adapter` pins MoonFrame `0.10.0`, reads CSV, performs a real
column selection and null cleanup, writes and reopens Parquet, and emits
schema-aware START/COMPLETE RunEvents. The nested module has success and
missing-column tests, while `scripts/verify_moonframe_adapter.py` validates both
events against the official OpenLineage schema and reconstructs the COMPLETE
event through `openlineage-python 1.55.0`. The nested module has 3 tests,
including invalid run metadata rejected before input I/O.

## P2: Scale and release engineering

### P2.1 Independent graph oracle and benchmark

**Status:** complete in nightly/2026-12-11

Add an independently implemented graph oracle for small random DAGs and cyclic
graphs, plus reproducible query benchmarks with clearly stated hardware and
data sizes. Do not claim production-scale performance before measuring it.

`scripts/verify_graph_oracle.py` now generates deterministic DAG and cyclic
graphs including self-loops, derives ordered upstream/downstream queries
independently in Python, and compares exact ordered results with the CLI in CI.
`scripts/verify_graph_stress.py` checks 800 layered jobs, a 120-node ring, and
a 10,000-job linear chain in release mode; `scripts/verify_snapshot_matrix.py`
checks 13 corruption and replay cases.

`scripts/benchmark_graph.py` measures the complete release-profile CLI workflow
(with `--debug` available separately) on reproducible linear graphs and records
the profile, hardware, input sizes, repeats, and medians. CI runs a smoke case;
no performance threshold is asserted because GitHub runners and local hardware
differ.

### P2.2 Exact-version release verification

**Status:** complete in nightly/2026-12-11

After a release, install the exact Mooncakes version in a fresh consumer,
run the documented example, and verify the public package contents match the
tagged commit.

`scripts/verify_release_consumer.py` requires a clean checkout, installs the
exact registry version into a temporary consumer, compares critical source
hashes, runs 3 public API tests on default and native targets, and executes all
14 documented CLI workflows from the installed archive. Release evidence is
emitted as JSON and is keyed to the source commit.

## Nightly selection

Each nightly run must complete at least four independently verifiable
increments. A larger workflow may count as one increment when paired with a
second increment such as an independent oracle, malformed-input suite, exact
consumer check, or released example; the remaining increments must add distinct
code, tests, or release evidence. Selection prioritizes:

1. a confirmed correctness defect;
2. a prerequisite for an already promised workflow;
3. the highest user-visible risk or incomplete capability found by the current
   audit, even if it is not yet listed above;
4. documentation/tests only when no implementation work is ready.

The run must stop rather than invent requirements or weaken an acceptance
criterion to make a test pass.

## Reality and error-correction gate

Before accepting a feature, answer all of these questions with repository
evidence:

1. Which real data-pipeline problem does it solve?
2. What are the concrete inputs, outputs, preconditions, and failure results?
3. Can a clean consumer install and run it without private services or hidden
   manual steps?
4. What happens with malformed, stale, duplicate, out-of-order, oversized, or
   interrupted input?
5. Does the documentation state only behavior already proven by code and tests?
6. Is a simpler existing MoonBit package or OpenLineage component a better
   fit?

Each nightly run must include an adversarial review of the current code and at
least one new regression check for a plausible defect. If a known correctness
problem exists, fixing it takes priority over a new feature. Do not use
manufactured usage data, unmeasured performance claims, synthetic success paths,
or mock-only demonstrations to establish maturity.

## Maturity parity gate

The user considers MoonLineage ready to report only when its engineering
maturity is comparable to the accepted SwarmCrate and CairnDom projects. This
is a capability threshold, not an exact line-count copy:

- every declared core workflow is implemented end to end;
- at least 80 meaningful MoonBit core test blocks pass on both Wasm GC and JS;
- at least 100 independent CLI, real-file, malformed-input, fault, and consumer
  scenarios pass on Windows and Linux;
- graph and chronology logic have independent oracles rather than tests derived
  from production algorithms;
- snapshots, state transitions, limits, corruption, and interruption recovery
  have explicit tested semantics;
- exact Mooncakes releases install in fresh consumers and run documented flows;
- README, proposal, roadmap, compatibility, licensing, and acceptance evidence
  match implemented behavior;
- no known P0/P1 correctness defect remains;
- the final gate is repeated through three consecutive feature-free audit runs.

The 80-test core threshold was reached in nightly/2026-12-14 and the suite now
contains 107 tests after the 2026-12-18 audit, including native CI coverage. The
formal ledger contains 253 de-duplicated executable scenarios, including
independent chronology, schema, wide-schema, generated-SQL, snapshot, graph,
and stress oracles. The 2026-12-17/18 audits closed a deeply nested JSON
stack-overflow crash, an adapter real-path alias collision, SQL token
amplification, inconsistent shorthand Schema metadata, quadratic wide schema
scans, adapter nonexistent-output alias collisions, whitespace-padded line
limit bypass, public constructor/serializer mutable aliasing, snapshot
envelope depth rejection of maximum-depth events, and indentation-expanded
snapshot self-replay overflow. The remaining
maturity-gate work is
continued adversarial hardening, three consecutive feature-free audit rounds,
and final cross-platform evidence review.

Each nightly run should send a concise progress report with implemented changes,
verification results, released version, and remaining risks. This report must
not describe routine progress as parity maturity. Additional urgent
notification is appropriate only when the gate is met or user action is needed.

## December delivery schedule

The nightly window starts at 22:00 and hard-stops at 23:30 Beijing time.
Preflight begins immediately when the heartbeat arrives, followed by substantive
development or audit; unless explicitly stopped by the user or blocked, the run
must not end early and must continue real work through 23:30. Each run must
spend at least 90 minutes on substantive implementation, defect, audit, test,
or verification work and complete at least four independently verifiable
increments. Idle waiting, repeated tests, pure documentation edits, and split
assertions do not count toward the work or increments.

| Dates | Objective |
| --- | --- |
| 2026-12-13 to 2026-12-16 | Raise the suite to 80 meaningful tests and independent CLI/consumer scenarios to 100 with four increments per nightly run |
| 2026-12-17 to 2026-12-19 | Independent audit, fault/scale tests, documentation, and release candidate |
| 2026-12-20 to 2026-12-21 | Close audit findings and prepare the feature-free candidate |
| 2026-12-22 | Internal feature-complete and maturity-gate target |
| 2026-12-23 to 2026-12-27 | Feature freeze: three-or-more audit rounds and defect fixes only |
| 2026-12-28 to 2026-12-30 | Final independent regression, exact-version install, and submission evidence |
| 2026-12-31 | Final `main` verification, Mooncakes release, and submission evidence |

If a milestone slips, reduce speculative scope rather than removing an
acceptance requirement or claiming incomplete work.

## Nightly gate

No commit is accepted unless all applicable checks pass:

```bash
python scripts/check_toolchain.py
moon build --release --deny-warn
moon fmt --check
moon check --deny-warn
moon test
moon test -p 404-32/moonlineage --target wasm-gc
moon test -p 404-32/moonlineage --target js
python scripts/verify_cli.py
python scripts/verify_openlineage.py \
  compat/run-event.json \
  _build/compat/run-event.roundtrip.json
python scripts/verify_openlineage_variants.py compat _build/compat
```

Any new workflow also needs a runnable example and failure-path tests.

## Release policy

- Nightly work is performed directly on `main`; no nightly branch or worktree is
  created.
- A completed milestone is committed and pushed only after every gate passes.
- The matching Mooncakes version is published and registry verification is
  performed as part of the same completed release.
- README and proposal claims must change in the same commit as the code that
  makes them true.
