# MoonLineage Development Roadmap

This roadmap is a delivery contract, not a feature wish list. A milestone is
complete only when its code, tests, documentation, examples, and release
evidence all exist. Unimplemented work must remain explicitly marked as
planned.

The roadmap is also a living engineering hypothesis. The development process
must reassess the repository, tests, CI, published package, pinned upstream
specification, reference projects, and any observed defects before selecting
work. New evidence may reorder, replace, add, or defer items. Material priority
changes must explain the evidence and effect on quality and release milestones
rather than blindly following this list.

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

The development and audit process must never use stale, out-of-order, or
unrelated state as evidence for a current diagnosis. This applies directly to
lineage events:
run identity, event time, ingestion order, and latest observed state are
distinct facts.

## P0: Correctness and complete RunEvent lifecycle

### P0.1 Event chronology and job-state semantics

**Status:** complete; hardened on 2026-12-16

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

Provide an explicitly versioned snapshot containing the accepted source events
needed to reconstruct graph indexes deterministically. Loading a snapshot then
replaying the same events must produce deterministic queries and must reject
incompatible or corrupted snapshots.

The CLI persists compact snapshots, accepts snapshots as query inputs for
impact/upstream/status, and merges incremental events with `snapshot-update`
while enforcing combined event-count and output-byte budgets.

## P1: User-visible governance workflows

### P1.1 Schema compatibility policy

**Status:** complete on 2026-12-10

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

**Status:** complete on 2026-12-12

Support a documented SQL subset covering direct projections, aliases,
`UNION ALL`, and simple inner joins. Unsupported constructs must fail
explicitly instead of returning partial or fabricated lineage.

The parser supports direct column references, output aliases, table aliases via
`AS`, multiple equality-based `INNER JOIN`s with `AND`-joined conditions, and
`UNION ALL` branches with matching output names and positions. CTEs, subqueries,
functions, window expressions,
star projection, outer joins, and additional clauses fail with actionable
errors. The CLI and library return no partial report on failure.
`scripts/verify_column_oracle.py` independently generates 20 multi-join,
multi-branch `UNION ALL` queries with expected ordered mappings.
`scripts/verify_column_scale.py` guards 80,000 projections, a 20,000-JOIN alias
chain, and 28,000 union branches under a combined release-mode time budget
after replacing linear alias/source scans with hash indexes. SQL text above
1 MiB is rejected before tokenization, and oversized input has an independent
CLI resource regression.

### P1.3 MoonBit data-stack adapters

**Status:** complete on 2026-12-13

Add runnable examples using a MoonBit DataFrame/Parquet/SQL project where a
stable API exists. Tests must verify emitted events through the same official
OpenLineage conformance path.

`examples/moonframe-adapter` pins MoonFrame `0.10.0`, reads CSV, performs a real
column selection and null cleanup, writes and reopens Parquet, and emits
schema-aware START/COMPLETE RunEvents. The nested module has success and
missing-column tests, while `scripts/verify_moonframe_adapter.py` validates both
events against the official OpenLineage schema and reconstructs the COMPLETE
event through `openlineage-python 1.55.0`. The nested module has 10 tests,
including invalid run metadata rejected before input I/O, nullable key cleanup
that verifies retained Parquet values and non-key null preservation, direct
library rejection of identical input/output paths, destination parent/regular
file and input-file preflight before CSV I/O, leap-second run-time ordering
between adjacent seconds and the next minute in both current-source and
published-dependency resolutions, and independent START and COMPLETE schema
containers for direct callers. The public
`paths_are_equivalent` API and `run_dataframe_adapter` share the same
cross-platform alias logic as the CLI.
Parquet output is staged to an exclusively reserved same-directory temporary
file, reopened for validation, and atomically renamed; the CLI verifier proves
that a hardlink alias to the CSV input cannot overwrite the CSV. Staging names
use a short fixed prefix so near-limit valid output basenames do not fail.
The CLI writes a validated transaction manifest in the system temporary
directory, backs up existing outputs before publication, restores both on
handled failures, and supports explicit `recover <run-id>` after interruption;
the verifier exercises commit, rollback, recovery, manifest/output/backup path
collisions (including case aliases), self-manifest backups, 1 MiB manifest
bounds, and empty temporary-directory environment behavior.
Two nonexistent output paths are compared with an isolated same-directory
filesystem probe on every platform, so Windows and default macOS filesystems
reject actual case/normalization aliases while Linux case-sensitive
filesystems keep distinct names allowed.

## P2: Scale and release engineering

### P2.1 Independent graph oracle and benchmark

**Status:** complete on 2026-12-11

Add an independently implemented graph oracle for small random DAGs and cyclic
graphs, plus reproducible query benchmarks with clearly stated hardware and
data sizes. Do not claim production-scale performance before measuring it.

`scripts/verify_graph_oracle.py` now generates deterministic DAG and cyclic
graphs including self-loops, derives ordered upstream/downstream queries
independently in Python, and compares exact ordered results with the CLI in CI.
`scripts/verify_graph_stress.py` checks 800 layered jobs, a 120-node ring, and
a 10,000-job linear chain in release mode; `scripts/verify_snapshot_matrix.py`
checks 13 corruption and replay cases.
`scripts/verify_graph_ingest_scale.py` checks two-event 52,000-dataset fan-in
ingestion and duplicate dataset lists under a combined time guard.

`scripts/benchmark_graph.py` measures the complete release-profile CLI workflow
(with `--debug` available separately) on reproducible linear graphs and records
the profile, hardware, input sizes, repeats, and medians. CI runs a smoke case;
no performance threshold is asserted because GitHub runners and local hardware
differ.

### P2.2 Exact-version release verification

**Status:** complete on 2026-12-11

After a release, install the exact Mooncakes version in a fresh consumer,
run the documented example, and verify the public package contents match the
source commit.

`scripts/verify_release_consumer.py` requires a clean checkout, installs the
exact registry version into a temporary consumer, compares critical source
hashes, runs 5 public API tests on default and native targets, and executes all
16 documented CLI workflows from the installed archive. Release evidence is
emitted as JSON and is keyed to the source commit.

## Development selection

Work is selected by impact and rejected when it cannot be verified:

1. a confirmed correctness defect;
2. a prerequisite for an already promised workflow;
3. the highest user-visible risk or incomplete capability found by the current
   audit, even if it is not yet listed above;
4. documentation/tests only when no implementation work is ready.

Changes must not invent requirements or weaken an acceptance criterion to make
a test pass.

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

Meaningful changes must include adversarial review and a regression check for
each plausible defect. If a known correctness problem exists, fixing it takes
priority over a new feature. Do not use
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

The 80-test core threshold was reached on 2026-12-14 and the suite now
contains 137 tests after the 2026-12-26 follow-up three-pass audit, including native CI
coverage. The formal ledger contains 421 de-duplicated executable scenarios,
including
independent chronology, schema, wide-schema, generated-SQL, SQL-scale,
snapshot, graph, graph-ingest-scale, graph-run-scale, and stress oracles. The
2026-12-17 through
2026-12-20 audits closed a deeply
nested JSON stack-overflow crash, an adapter real-path alias collision, SQL
token amplification, inconsistent shorthand Schema metadata, quadratic wide schema
scans, adapter nonexistent-output alias collisions, whitespace-padded line
limit bypass, public constructor/serializer mutable aliasing, snapshot
envelope depth rejection of maximum-depth events, indentation-expanded
snapshot self-replay overflow, same-bucket quadratic dedup scans, merged
snapshot output overflow, large-number Double-rounding false dedup, quadratic
long-exponent normalization, and overflowed parsed-number equality. The
2026-12-20 audit additionally closed quadratic SQL alias/source deduplication,
quadratic per-job dataset membership scans, incomplete Unicode bidi/control
escaping in diagnostics and JSON output, rounded-Double `ordinal_position`
acceptance/rejection errors, direct-decoder mixed-family inconsistency, and
destructive hardlink Parquet publication over a CSV input. The
2026-12-20 follow-up also removed destination-name-derived staging suffixes
that could exceed filesystem component limits for near-limit output names. The
same audit closed a Windows Unicode case-alias collision where two nonexistent
outputs normalized only under ASCII and collapsed to one NTFS file. The
follow-up generalized the filesystem probe across platforms so macOS
case/normalization-insensitive volumes receive the same protection. The
final follow-up added a direct exclusive placeholder fallback when an isolated
probe directory would exceed near-limit path lengths. The
2026-12-21 audit additionally closed public event/source-view mutation of
stored graph state, destructive in-place `snapshot`/`snapshot-update` paths,
direct adapter-library path collisions, and stale package target metadata. The
same-day follow-up closed shallow dataset copying in `LineageEvent::new`,
missing recursive encoding of nested schema children, Windows max-path staging
names that failed for long parent directories, linear per-job run membership
and adjacency insertion scans, silent success on unknown CLI dataset targets,
the whitespace-only line-length bypass, ambiguous dotted Schema Diff paths,
shared adapter START/COMPLETE schema containers, direct adapter destination
preflight drift, root and adapter leap-second ordering, and overly permissive
URI authority and fragment validation. The 2026-12-22 pre-freeze batch added
mixed-case SQL identifier preservation, iterative programmatic-JSON depth
guards, shared-locked stable file reads, Python-consumer time compatibility,
and adapter CLI transaction manifests with backup/rollback/recovery. Its
follow-up closed a silent Parquet loss when an output path equals the temporary
transaction manifest, cross-role backup/manifest path aliases during recovery,
unbounded manifest reads, empty temporary-directory variables spilling a
relative manifest, FIFO inputs blocking before the regular-file check, and
stale preserved Schema fields after callers clear or revive schema facets.
The same follow-up serialized overlapping adapter writers with ordered,
sharded cross-process output locks after a race audit reproduced mixed
Parquet/event pairs from different runs, and serialized concurrent in-place
`snapshot-update` commands before base loading after a parallel audit
reproduced lost snapshot updates. The 2026-12-23 feature-free audit blocked
new adapter runs from overlapping unresolved transaction outputs, replaced
recursive programmatic JSON/schema cloning, encoding, and diffing with
explicit stacks, normalized graph-admitted programmatic events through the
official decoders, moved atomic text staging writes onto the reserved handle,
removed split-array allocation from NDJSON scanning, expanded read-only
coordination locks to 4,096 shards, and tightened adapter and manifest
path/handle identity checks. The follow-up reserved all internal lock and
manifest basenames from CLI outputs, streamed temporary-directory manifest
scans, and rejected non-finite programmatic JSON numbers. The audit
also replaced recursive compact JSON stringification with an iterative
MoonBit task stack and unified output locking across full `snapshot`
regeneration and in-place `snapshot-update`. The same audit fixed the adapter's
double leap-second adjustment when paired with the current parser, added a
verifier-built temporary workspace mapping adapter tests to current source,
and added an isolated published-dependency verification path. A follow-up
reproduced Unicode/case
path aliases selecting different lock shards on Windows and changed both
snapshot and adapter coordination to canonical-directory sharding. The same
audit added pre-parse transaction-manifest JSON depth rejection and restored
root CLI realpath/path metadata checks so locked input files replaced during a
read fail instead of returning stale events. The same night reduced review
risk by splitting MoonBit production and blackbox tests into focused modules,
selecting an explicit non-nightly CI toolchain channel, adding an offline HTML/SVG impact
report, and documenting the language split and a reproducible end-to-end case.
The 2026-12-24 feature-free audit hardened that report with visible control/Bidi
escapes, bounded labels and list rows, an 8 MiB pre-render budget plus exact
post-render check, concurrent-writer and snapshot-backed regression coverage.
It also added a self-contained package-archive check that runs all core tests
and default+native versions of both report modes from the extracted Mooncakes
ZIP. A follow-up budget audit corrected the report preflight to count upstream
dataset labels in both their SVG-tooltip and HTML-list occurrences, with a
line-limit-compliant amplification regression, and tightened exact-release
consumer checks to require report-byte and snapshot/event equivalence. An
independent deterministic report-budget oracle now checks 30 mixed graphs and
six preserved-output preflight rejections in CI.
New report generation is covered by a release-mode 10,000-event star-graph scale
guard with bounded output verification.
The 2026-12-24 release completed three feature-free release audit passes and
verified exact `0.21.1` installation, but an independent boundary audit then
found three missed cases: UUID letter-case split one run identity, `:60` was
accepted at non-leap UTC instants, and slash combinations could collapse
dataset labels in HTML reports. `0.21.2` fixes all three with core and CLI
regressions, known-IERS leap-second policy documentation, refreshed report
samples/screenshots, cross-platform CI, and an exact-registry consumer/adapter
gate. The next full-project audit then found that graph-level idempotency
still separated otherwise identical RunEvents differing only in UUID case;
`0.21.3` canonicalizes source-event buckets, fingerprints, and exact equality
while preserving the first stored spelling. The following audit then found
plain CLI `impact`/`upstream`/status output still used ambiguous `a/b/c`
concatenation; `0.21.4` shares the quoted namespace/name formatter across text,
diagnostics, and HTML. A final same-day deep pass then found that standard
`ParentRunFacet`, `JobDependenciesRunFacet`, and `LineageFacet` UUID references
were still compared case-sensitively and split otherwise identical events;
`0.21.5` canonicalizes only those official-schema UUID references, recurses
through forwarded standard facets, leaves opaque custom-facet values untouched,
and preserves original source spellings in snapshots. Two subsequent full
audits then found adapter update visibility gaps, reserved-keyword SQL
acceptance, trailing CLI arguments, an upstream benchmark that measured an
empty traversal, incomplete DatasetEvent/JobEvent consumer facet checks, and
the remaining OpenLineage mixed-family mismatch. `0.21.6` stages and syncs both
adapter outputs before atomically replacing files, keeps pre-publication
interruption recoverable, rejects reserved SQL identifiers and trailing
`demo`/`help` arguments, preserves schema-valid RunEvent `dataset` and
DatasetEvent `run` extensions, benchmarks full upstream traversal, and
reconstructs all variant facet containers in independent consumer checks.
Further boundary review expanded the reserved SQL keyword set and fixed
pre-publication replacement of existing Windows read-only outputs, including
manifest-tracked fallback and rollback handling; `0.21.8` carries those fixes.
Three subsequent independent passes found that those fixes were narrower than
claimed: generic CLI and direct adapter writers still failed on Windows
read-only targets, a canonical Run UUID could be reassigned across jobs,
adapter recovery was UUID-case-sensitive, backup cleanup failures were ignored
after the manifest was removed, and the SQL keyword coverage/release wording
overstated its scope. `0.21.10` centralizes fixes for all five areas, adds a
published transaction phase and fault-injection regressions, and records the
historic tag/registry provenance boundaries explicitly. The maturity parity
criteria are claimed only for the latest corrected `0.21.10` release within its
declared scope. A second set of three independent passes then found that
programmatic preserved number text could bypass JSON validation, concurrent
recovery could act on a pre-lock manifest and delete newly committed outputs,
the generic read-only move-aside fallback had an unmanifested hard-kill window,
and published recovery accepted missing outputs. `0.21.11` fixes those root
causes, makes generic/read-only publication atomic after clearing the attribute,
revalidates manifests after locks, and claims maturity only for the latest
`0.21.11` release.
The revised contest baseline requiring `moonc >= 1.0.0-rc3` is enforced from
`0.21.12` onward. Calls previously rejected only below rc1 (including rc1 and
rc2) now fail `scripts/check_toolchain.py`; the full gate and exact consumer
evidence were regenerated under rc3.

## Project verification gate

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
python scripts/verify_column_scale.py
python scripts/verify_graph_ingest_scale.py
python scripts/verify_openlineage.py \
  compat/run-event.json \
  _build/compat/run-event.roundtrip.json
python scripts/verify_openlineage_variants.py compat _build/compat
```

Any new workflow also needs a runnable example and failure-path tests.

## Release policy

- Development work is performed directly on `main`; temporary branches or
  worktrees are not required.
- A completed milestone is committed and pushed only after every gate passes.
- During a multi-commit correction batch, commits continue on `main`
  while Mooncakes retains the last verified stable version. Once the batch is
  complete, one semver version is selected, published once, and verified by the
  registry and fresh-consumer flow.
- README and proposal claims must change in the same commit as the code that
  makes them true.
