# Independent audit log

This file records feature-free audit rounds with reproducible evidence. Random
oracles are development checks and supplement, rather than replace, committed
CI scenarios.

## 2026-12-24 feature-free round

### Defects found and corrected

- HTML report control and bidirectional formatting characters were initially
  written as numeric HTML entities, which browsers decode back to active
  formatting controls. Reports now use visible `\u{...}` escapes and enforce a
  no-script/no-network Content-Security-Policy.
- Report source labels embedded the caller-provided absolute input path,
  leaking local directory layout and making identical reports differ by
  machine. Labels now use only the input basename.
- Long entity-expandable labels could amplify a bounded input into a very large
  HTML string. Reports now cap list/SVG rendering, truncate visible SVG labels,
  estimate worst-case output before rendering, and retain an exact 8 MiB
  post-render byte check. The first estimate counted upstream dataset labels
  only once even though each appears in both an SVG tooltip and the HTML list;
  the preflight now counts both full occurrences while keeping downstream
  dataset and job labels at one, with a line-limit-compliant three-label
  regression that previously bypassed the estimate. A companion valid
  downstream-only boundary verifies the tighter model avoids false rejection.
- Concurrent report writers, failed unknown-target generation, oversized
  generation, invalid snapshot input, and snapshot-backed reporting now have
  explicit atomicity, preservation, equivalence, and scale regressions.
- The package archive verifier now rejects `_build`, cache, `.mooncakes`,
  `__pycache__`, `.pyc`, and workspace entries; extracts the generated
  Mooncakes ZIP; and runs core tests, event and snapshot reports on both default
  and native targets, and five public API tests from a separate local workspace
  consumer on default and native targets. The exact-release consumer verifier
  now also requires the installed event report to byte-match the packaged
  example, checks graph/CSP markers, and normalizes only the source basename to
  assert snapshot/event report byte equivalence.

### Random and differential oracles

All checks below were executed against the current MoonBit implementation in
addition to the committed 132-test and 393-scenario gates:

| Check | Result |
| --- | --- |
| Python `Decimal` equivalence for 3,000 generated event lines | 268 unique values matched exactly |
| Extreme UTC-offset chronology pairs | 100/100 status selections matched |
| Random cyclic graph reachability, both directions (two seeds) | 65 graphs, all referenced targets matched |
| Random nested schema compatibility trees | 60/60 change sets and exit codes matched |
| Generated multi-branch `UNION ALL` SQL | 60/60 source/order/input mappings matched |
| Independent RFC 3986 URI guard | 125/125 syntax acceptance results matched |
| Official OpenLineage 2.0.2 schema on random mixed events | 60/60 validated after round trip |
| Mixed-family hostile-name snapshot round trips | 120/120 lossless and replayable |
| Malformed JSON mutation corpus | 153 rejected cleanly, 7 still-valid variants parsed |
| Multi-run shuffled lifecycle status | 40 randomized three-run jobs matched |
| Concurrent in-place snapshot updates | 20 parallel writers retained all 21 events |
| Event/snapshot HTML report oracle (two seeds) | 65 random graphs byte-equivalent except source label |
| Hostile-label report budget bound | 30 randomized reports stayed below predicted upper bounds |
| Independent report budget oracle | 30 deterministic mixed graphs stayed below the upper bound; 6/6 oversized preflights preserved old output |
| Huge malicious report preflight | 10.8 MiB input rejected in 0.72s, old output preserved |
| 10,000-event release report scale | 6,847-byte bounded report in 1.015s standalone (up to about 3.4s under full-gate load) |

### Commands and CI

The full local gate passed: toolchain check, `moon info`, release build, format,
strict check, 132 tests on default/Wasm GC/JS/native, package archive plus local
consumer, report scale, CLI/input/snapshot matrices and oracles, graph/schema/
SQL/column scales, MoonFrame adapter module and interoperability, official
OpenLineage Schema and Python consumer, benchmark smoke, and `moon package
--list`.

GitHub Actions is configured to use the explicit MoonBit `pre-release` channel
and never cancel an in-progress `main` run. The `0.21.1` release contains this
audit batch; final publication and exact-version consumer evidence follow.

## 2026-12-24 final release audit

After the feature-free code audit above, the release was rechecked through three
consecutive feature-free passes on the release candidate. No new product
feature was added during these passes.

### Pass 1: runtime, tests, and package archive

- Re-ran the full local product gate at the bumped release manifest: toolchain
  minimum, `moon info`, release build, formatting, strict check, 132 tests on
  default/Wasm GC/JS/native, self-contained package archive with default/native
  report modes and five default/native consumer API tests, CLI/input/snapshot
  matrices, all independent oracles, scale/stress guards, official OpenLineage
  Schema and Python consumer checks, benchmark smoke, and `moon package --list`.
- Added byte-for-content comparison to the package archive verifier, so a
  present file with altered content can no longer pass extraction checks.
- The 30-case independent report-budget oracle and six preserved-output
  preflight cases passed.

### Pass 2: registry artifact and fresh consumer

- The first dry-run from the deeply nested checkout with a non-ASCII Windows
  user path hit MoonBit's legacy path-length limitation while checking extracted
  core sources. Repeating the same committed tree from short ASCII path
  `C:\ml\mlrel20261224` passed `moon publish --dry-run` with `202 Accepted`.
- `0.21.0` published successfully, then exposed a verifier defect rather than a
  package defect: the exact consumer script hashed raw Windows CRLF working-tree
  bytes while Git and Mooncakes use canonical LF bytes. The committed package
  content was verified to match the Git blob for all 40 source/interface/
  manifest files.
- The verifier now hashes committed `HEAD` Git blobs, and the package verifier
  compares normalized source content. `0.21.1` was committed, dry-run checked,
  published with `200 OK`, and verified from a fresh exact-version consumer.
- [release-evidence-0.21.1.json](release-evidence-0.21.1.json) records 40/40
  source hashes, exact version installation, five default and five native public
  API assertions, and all eighteen installed CLI workflows. Installed event and
  snapshot reports also passed packaged-example byte equality, CSP/graph checks,
  and source-basename-normalized equivalence.
- `verify_moonframe_adapter_module.py` passed 10 default and 10 native tests in
  both the temporary current-source workspace and the isolated published
  `0.21.1` dependency project. The end-to-end CSV-to-Parquet adapter and failure
  checks also passed.

### Pass 3: requirements, documentation, and maturity gate

- Rechecked all nine acceptance requirements, Apache-2.0 license, pinned
  OpenLineage/MoonFrame third-party notices, public repository history, README
  installation/usage/limitations, runnable examples, CI coverage, and test
  counts.
- Checked every local Markdown link, all 393 de-duplicated executable scenarios,
  stale version references, and release evidence consistency. Historical
  `0.20.x`/`0.21.0` changelog entries remain intentionally, and no current
  installation or dependency reference points to a superseded version.
- At the completion of this release pass, no known P0/P1 correctness defect
  remained and the parity gate was recorded as satisfied for `0.21.1`.
  A subsequent independent boundary audit found three missed cases, so that
  earlier claim is superseded by the corrected `0.21.2` verification below.

## 2026-12-25 external boundary audit and 0.21.2 remediation

### Defects found and corrected

- **P1 run identity:** UUID validation accepted upper- and lowercase spellings,
  but per-job and graph run indexes used raw event strings. START with a
  lowercase RFC 9562 UUID followed by COMPLETE with uppercase letters created
  two run records and reported `active_runs=1`. Run-index keys now normalize
  ASCII `A-F` to `a-f`; stored source events, snapshots, and the first observed
  `run_id` spelling remain unchanged for lossless replay and auditability.
- **P2 leap-second placement:** `:60` was accepted at every time-of-day/date.
  Standard validation now subtracts the explicit offset and requires
  `23:59:60 UTC` on a known positive IERS leap-second date from `1972-06-30`
  through `2016-12-31` (27 dates, including `2016-12-31`). Equivalent local
  offsets are accepted; ordinary minutes and unknown/future dates are rejected.
  The policy and update procedure are documented in `docs/event-semantics.md`
  and mirrored by the independent chronology oracle.
- **P2 report identity:** concatenating `namespace/name` made
  `(namespace=a/b, name=c)` and `(namespace=a, name=b/c)` render as the same
  visible and tooltip label `a/b/c`. Dataset and job labels now render as
  explicit quoted `namespace="..." · name="..."` fields with quote/backslash
  escaping, preserving HTML/control/Bidi safety and bounded
  rendering while keeping the two identities distinct.

### Regression and release evidence

- Core tests increased to 133, adding mixed-case UUID run identity, source-view
  preservation, snapshot replay, known leap-second offsets, illegal leap-minute
  rejection, and invalid future-date coverage. Adapter fixtures use the known
  `2016-12-31T23:59:60Z` instant and reject `2026-12-01T12:34:60Z` before
  outputs are created.
- CLI scenarios increased to 396 (CLI 74), adding case-variant `status-json`,
  `validate`/`validate-json` illegal-leap rejection, and ambiguous namespace/
  name HTML report regressions. The checked-in report example and README/social
  screenshots were regenerated from the fixed CLI.
- Full local and Windows/Linux CI gates, package archive, `0.21.2` publication,
  exact fresh-consumer hashes/API/18 CLI workflows, and MoonFrame current plus
  published-dependency tests are recorded in
  [release-evidence-0.21.2.json](release-evidence-0.21.2.json) and the final CI
  run. That release gate was superseded by the next full-project audit below.

## 2026-12-25 full-project audit and 0.21.4 remediation

### Defects found and corrected

- **P2 graph-level UUID idempotency:** `0.21.2` unified per-run state indexing
  for RFC 9562 UUID case variants, but graph source-event buckets,
  fingerprints, and exact equality still used the raw `runId` string. Two
  otherwise identical START events differing only by UUID letter case were
  counted as two de-duplicated RunEvents (`input_events=2, run_events=2`
  instead of `run_events=1`). Event identity now uses a canonical UUID-case
  encoding view for buckets, fingerprints, and exact equality, while the stored
  source event keeps its first accepted spelling for lossless snapshots and
  replay. START/RUNNING/OTHER/COMPLETE remain distinct states.
- **P2 plain-CLI identity ambiguity:** the `0.21.2` quoted namespace/name fix
  was initially applied only to HTML reports. Plain `impact`, `upstream`,
  `demo`, and `status` output still rendered `(namespace=a/b, name=c)` and
  `(namespace=a, name=b/c)` as identical `a/b/c` lines. Shared
  quote/backslash-escaped `namespace="..." · name="..."` helpers now drive
  terminal lists, target/job/schema diagnostics, and HTML reports together,
  while JSON retains separate fields and `qualified_name()` remains a public
  compatibility helper.
- Refreshed the ignored screenshot generator's old `0.21.1` footer/chip text
  and stale `132 tests`/`393 scenarios` statistics so regenerated CLI and
  Social Preview artwork identify `0.21.4`, `133`, and `397`; this was
  generated-asset metadata, not product behavior.

### Full-project coverage and fresh adversarial checks

- Manifest/docs/evidence: version, dependencies, license/third-party notices,
  links, release evidence and CI state reviewed. The README roadmap still
  described pre-release audit/final-publish work and was updated to the
  post-release audit and patch-release process.
- Time/RFC 3339/IERS: fetched the authoritative IANA `leap-seconds.list` and
  compared all 27 positive leap-second dates (excluding the initial 1972-01-01
  TAI-UTC step) against implementation, independent chronology oracle, and core
  fixture. All three matched 27/27. Converted every known leap second through
  seven positive/negative timezone offsets: 27/27 accepted; wrong local minute
  and future `2026-12-01T12:34:60Z` cases rejected 11/11. A separate randomized
  RFC 3339 corpus accepted 100 valid dates/times/offsets/fractions and rejected
  50 invalid calendar, time, offset, fractional, and trailing-character forms.
- Graph/UUID: fresh 434-event mixed-case corpus with 84 case-only semantic
  duplicates produced 350 de-duplicated RunEvents and 25 active runs exactly;
  another 30 pairs combining UUID case, reordered object keys, and equivalent
  numeric spellings collapsed 60 inputs to 30 RunEvents exactly.
  Core regression covers duplicate START suppression, mixed-case COMPLETE
  merging, first-spelling preservation, and snapshot replay. The independent
  chronology oracle canonicalizes UUID run keys and adds a mixed-case
  START/COMPLETE scenario; chronology scenarios increase to 43 and the formal
  ledger to 397. A fresh graph differential over 20 random DAGs queried two
  targets in both directions and matched ordered datasets and affected jobs
  40/40.
- SQL column lineage: fresh 60-case independent differential over random 1–3
  table INNER JOINs, mixed-case aliases/columns/keywords, multiple projections,
  and 1–3 UNION ALL branches matched source-table order, output spelling, and
  input mappings 60/60.
- Schema compatibility: fresh 40-case recursive differential with dots,
  backslash escapes, additions/removals/type changes, and missing/boolean
  nullability matched ordered changes, severity, compatibility, and exit code
  40/40.
- URI/OpenLineage: 16 RFC 3986 valid forms (including one-letter schemes,
  IPvFuture/IPv6 zone IDs, IPv4-embedded IPv6, userinfo, percent encoding) were
  accepted and 16 malformed forms were rejected. A second independent grammar
  corpus generated 50 valid hierarchical/opaque URIs (mixing compressed,
  embedded-IPv4 and zoned IPv6 literals, IPvFuture, userinfo, ports, queries,
  fragments and percent escapes) and accepted 50/50; 35 newly constructed
  malformed schemes, host/port/IP literals, escapes and forbidden characters
  were rejected 35/35 with exit 2, the expected `producer: expected URI`
  diagnostic, and no partial stdout. Twenty fresh random RunEvents
  spanning all states, timezone offsets, nested custom facets, schema facets,
  and extensions round-tripped byte-semantically and passed the official
  OpenLineage 2.0.2 Schema and Python consumer model 20/20. Separate fresh
  corpora of 20 DatasetEvents and 20 JobEvents also round-tripped exactly and
  passed their official Schema and Python model construction.
- HTML report: five hostile namespace/name pairs containing quotes, backslashes,
  slash ambiguity, embedded ` · name=` delimiters, newline/tab, and Bidi controls
  rendered as five distinct quoted identities with visible control escapes.
  Plain CLI dataset and job labels are asserted distinct for both slash and
  embedded-delimiter collisions. A 12-label hostile property check matched an
  independent quote/backslash/control-escaping model 12/12.
- Snapshot/CLI/adapter: mixed-case UUID snapshot replay and status paths are
  covered by the strengthened core/CLI regressions. Sixty fresh snapshot type,
  truncation, and nested-event mutations produced 1 valid accepted case and 59
  clean rejections with no panic, ICE, or partial stdout. Full local gates,
  `0.21.4` publication, exact fresh-consumer verification (40/40 hashes, 5
  default/native API tests, 18 CLI workflows), and MoonFrame current/published
  tests are recorded in [release-evidence-0.21.4.json](release-evidence-0.21.4.json).
  The parity gate is claimed only for this latest corrected release within its
  declared scope.
- Root JSON parser robustness: 60 fresh insert/delete/replace/truncate,
  duplicate-key, surrogate-escape, and overflow-number mutations produced 11
  still-valid cases and 49 clean exit-2 rejections with no panic or partial
  stdout.

## 2026-12-25 continued full-project audit and 0.21.5 remediation

- **P2 standard facet UUID identity:** two otherwise identical RunEvents whose
  only difference was the UUID letter case of `ParentRunFacet`
  `run.runId`/`root.run.runId` produced `input_events=2, run_events=2` instead
  of one de-duplicated event. The same issue applied to
  `JobDependenciesRunFacet` `upstream[].run.runId`/`downstream[].run.runId`,
  and `LineageFacet` `runId` fields in Run, Job, and Dataset events. The source
  bucket/fingerprint/equality view canonicalized only the top-level run ID,
  while RFC 9562 makes every UUID occurrence case-insensitive.
- Event identity now recognizes those three standard facets by their official
  `_schemaURL` prefix/file name, canonicalizes every standard UUID reference,
  recursively handles forwarded standard facets, and leaves ordinary custom
  facet payloads opaque and case-sensitive. Stored source events and snapshots
  retain the original UUID spelling; only identity comparison uses the
  canonical view.
- The core regression exercises RunEvent parent/dependency facets, JobEvent and
  DatasetEvent lineage facets, lossless snapshot replay, and custom-facet
  non-normalization. A new CLI scenario validates eight mixed events to four
  RunEvents/four jobs and snapshots five unique source events, proving both
  standard normalization and custom isolation. Core tests increase to 134 and
  the formal executable ledger to 398 (CLI 75).
- Fresh URI grammar audit: an independent RFC 3986 generator produced 50/50
  valid hierarchical or opaque URIs accepted (including IPv6 compression,
  embedded IPv4, zone IDs, IPvFuture, userinfo, port, query, fragment, and
  percent escapes), while 35/35 invalid schemes, authorities, IP literals,
  ports, escapes, and forbidden characters were rejected with exit 2, the
  expected `producer: expected URI` diagnostic, and no partial stdout.
- Additional code/spec review covered graph ingestion and transitive queries,
  snapshot replay and nesting limits, schema diff/policy, bounded SQL lineage,
  HTML/SVG report escaping and budget estimation, CLI atomic/recovery paths,
  MoonFrame transaction/lock recovery, and the hardened URI/time codecs. No
  additional defect was confirmed in those paths during this pass; unknown
  boundaries outside the exercised contract remain a continuing risk.
- The final `0.21.5` candidate passed the complete pre-publication gate once:
  toolchain check, generated interfaces, release build, format check, strict
  check, 134 core tests on default/Wasm GC/JS/native, package archive extraction
  and 134-test replay, CLI/input/snapshot matrices, 398-scenario ledger,
  graph/chronology/schema/column/report oracles and scale guards, OpenLineage
  2.0.2/1.55.0 checks for all event families, MoonFrame current-source default
  and native tests, benchmark smoke, and `moon package --list`.
- Fix commit `c9e2f8091c5f6d63d8f76e388d42088a45ef56a3` passed
  `moon publish --dry-run` and `moon publish` (`200 OK`). A clean exact-version
  consumer installed `404-32/moonlineage@0.21.5`, matched all 40 committed
  source/interface/manifest hashes, passed 5 public API tests on default and
  native targets, and passed all 18 installed CLI workflows. MoonFrame tests
  then passed against both the current workspace and the published `0.21.5`
  dependency on default/native targets, followed by the end-to-end CSV, Parquet,
  OpenLineage, and failure-path adapter check. Machine-readable evidence is in
  [release-evidence-0.21.5.json](release-evidence-0.21.5.json).

## 2026-12-26 two-pass audit and 0.21.6 remediation

Both audit rounds were read-only until findings were collected, then the
confirmed defects were fixed and verified together before one patch release.

- **P1 adapter update visibility:** replacing an existing large output moved
  Parquet and events to backups before new data was generated. A 500,000-row
  update completed successfully while `out.parquet` was absent for about 6.85
  seconds. Transactions now allocate same-directory stage paths, fully generate
  and sync both new outputs while old files stay visible, copy old files to
  synced temporary backups, and replace each output with an atomic rename.
  Legacy manifests without `stage` remain recoverable; interruption before
  publication leaves old outputs unchanged and recovery removes stage files.
  `run_dataframe_adapter_staged` separates logical dataset identity from the
  physical staging path.
- **P3 SQL identifier mode:** common SQL reserved words were accepted as table,
  column, or alias identifiers (`FROM select`, `a.from`, `AS where`). The
  bounded parser now rejects them explicitly while preserving supported valid
  queries and case-insensitive resolution.
- **P3 CLI argument mode:** `demo` and `help`/`--help`/`-h` silently ignored
  trailing arguments. They now print usage and exit 2.
- **OpenLineage top-level compatibility:** the official 2.0.2 `oneOf` accepts a
  RunEvent extension named `dataset` and a DatasetEvent extension named `run`.
  Both are now preserved through decode, graph ingestion, CLI round-trip, and
  snapshots; ambiguous JobEvent/DatasetEvent sibling payloads remain rejected.
- **Verification and benchmark corrections:** upstream benchmarking now queries
  the chain tail and measures all `N` upstream datasets instead of an empty
  result. DatasetEvent and JobEvent Python consumer reconstruction now builds
  dataset, job, input, and output facet containers and verifies preserved
  custom properties. Adapter regressions poll during a successful large
  overwrite and interrupt a transaction before publication, proving old outputs
  remain visible and recovery cleans staged files.
- **Fresh independent edge corpora:** 276 exact-decimal events collapsed to 138
  values; 455 valid RFC 3339 timestamps were accepted and 35 invalid forms
  rejected; 300 valid RFC 3986 URIs were accepted and 39 invalid forms rejected;
  120 random nested Schema Diff cases, 340 chronology order/equal-instant
  cases, 200 valid SQL lineage cases, and 60 random cyclic graph queries all
  matched independent Python expectations. Ninety OpenLineage Schema mutations
  produced no case where MoonLineage accepted a root-schema-invalid event; all
  differences were stricter constraints.
- Core tests increase to 135 and the formal executable ledger to 403 scenarios
  (column lineage 18, adapter 49).
- The final `0.21.6` candidate passed the complete pre-publication gate once:
  toolchain, interfaces, release build, fmt, strict check, 135 core tests on
  default/Wasm GC/JS/native, package archive extraction and 135-test replay,
  CLI/input/snapshot matrices, 403-scenario ledger, all graph/chronology/schema/
  column/report oracles and scale guards, OpenLineage 2.0.2/1.55.0 consumer
  checks with DatasetEvent/JobEvent facet reconstruction, MoonFrame current
  workspace default/native tests, full-traversal benchmark smoke, and
  `moon package --list`.
- Fix commit `ffe425164b1403f834709479cf05b657d5473d6d` passed
  `moon publish --dry-run` and `moon publish` (`200 OK`). A clean exact-version
  consumer installed `404-32/moonlineage@0.21.6`, matched all 40 committed
  source/interface/manifest hashes, passed 5 public API tests on default and
  native targets, and passed all 18 installed CLI workflows. MoonFrame tests
  then passed against both current source and the published `0.21.6` dependency
  on default/native targets, followed by the full CSV, Parquet, OpenLineage,
  visible-overwrite, interruption-recovery, and failure-path checks.
  Machine-readable evidence is in
  [release-evidence-0.21.6.json](release-evidence-0.21.6.json).

## 2026-12-26 post-release CI correction and 0.21.7

- The `0.21.6` Windows CI job passed, but Ubuntu failed in the newly added
  staged-interruption adapter test. The test called `kill()` only on the
  `moon run` launcher; on Linux the adapter child remained alive, completed
  publication, and changed the outputs before the assertion ran. This was a
  cross-platform test-harness defect rather than a rollback failure in the
  adapter transaction.
- The verifier now creates a POSIX session for that subprocess and terminates
  the full process group with `SIGKILL`; Windows uses `taskkill /F /T` to kill
  the same process tree. Both platforms therefore test the intended
  pre-publication interruption before recovery.
- `0.21.7` contains the deterministic cross-platform harness correction and
  keeps the `0.21.6` product fixes, 135 core tests, and 403-scenario inventory
  unchanged.
- Fix commit `9a3db6287e0a2a83aae925c06bdba6071a7d0cb6` passed
  `moon publish --dry-run` and `moon publish` (`200 OK`). A clean exact-version
  consumer installed `404-32/moonlineage@0.21.7`, matched all 40 committed
  source/interface/manifest hashes, passed 5 default/native public API tests,
  and passed all 18 installed CLI workflows. The corrected process-tree
  interruption test passed on Windows locally and is recorded in
  [release-evidence-0.21.7.json](release-evidence-0.21.7.json).

## 2026-12-26 boundary audit and 0.21.8 remediation

- **P3 SQL reserved identifiers:** the initial reserved-keyword set still
  accepted common standard keywords such as `CHECK`, `COLUMN`, `CONSTRAINT`,
  `SCHEMA`, `PROCEDURE`, `TRIGGER`, `MERGE`, `TRUNCATE`, `RETURNING`,
  `TRANSACTION`, and `PREPARE` as unquoted table, column, or alias names.
  The table was expanded to 118 entries and covered by core and CLI
  regressions. The later `0.21.10` three-pass audit corrected the
  “complete set” wording, expanded the guard to 141 entries, and fixed the
  first-unqualified-projection bypass.
- **P2 Windows read-only output replacement:** staging a replacement for an
  existing file with the Windows read-only attribute attempted `rename` over
  the protected destination, failed publication, and then rollback could not
  replace the same read-only path. Commit now falls back by moving the old
  output into its manifest-tracked backup, publishing the stage, and cleaning
  the backup; rollback uses the tracked stage path to quarantine a
  replace-blocked destination before restoring. POSIX keeps the direct atomic
  replacement path.
- Fresh property verification passed 120 exact-decimal duplicate pairs, 150
  generated valid URIs with invalid controls, and RFC 3339 valid/illegal
  leap-second boundaries. The formal ledger increases to 407 scenarios
  (column lineage 21, adapter 50).
- The final `0.21.8` candidate passed the complete pre-publication gate once:
  toolchain, interfaces, release build, fmt, strict check, 135 core tests on
  default/Wasm GC/JS/native, package archive extraction and replay,
  CLI/input/snapshot matrices, 407-scenario ledger, all graph/chronology/schema/
  column/report oracles and scale guards, OpenLineage schema and Python consumer
  checks, MoonFrame current-workspace default/native tests, benchmark smoke,
  and `moon package --list`.
- Post-publication adapter end-to-end verification exposed incomplete cleanup
  for the read-only fallback: Windows preserved the read-only attribute when
  moving the old output into its backup path, so ordinary deletion left the
  hidden backup behind. `0.21.9` clears the read-only attribute through
  `attrib.exe -R` on Windows before deleting tracked backups, quarantined
  rollback files, and stale stages; the full adapter suite confirms outputs
  publish and temporary files are fully removed.
- The final `0.21.9` candidate passed the complete pre-publication gate once:
  toolchain, interfaces, release build, fmt, strict check, 135 core tests on
  default/Wasm GC/JS/native, package archive extraction and replay,
  CLI/input/snapshot matrices, 407-scenario ledger, all graph/chronology/schema/
  column/report oracles and scale guards, OpenLineage schema and Python consumer
  checks, MoonFrame current-workspace default/native tests, benchmark smoke,
  and `moon package --list`.
- Fix commit `4563db1e95e615607c6eab917d01f58482239d3e` passed
  `moon publish --dry-run` and `moon publish` (`200 OK`). A clean exact-version
  consumer installed `404-32/moonlineage@0.21.9`, matched all 40 committed
  source/interface/manifest hashes, passed 5 default/native public API tests,
  and passed all 18 installed CLI workflows. MoonFrame tests passed against
  current source and the published `0.21.9` dependency on default/native
  targets, followed by the full CSV/Parquet/OpenLineage, visible-overwrite,
  read-only replacement, interruption-recovery, and failure checks. Evidence is
  in [release-evidence-0.21.9.json](release-evidence-0.21.9.json).

### 0.21.9 post-release coverage review

- Re-read manifest/tag/CI/docs, OpenLineage event families and facets, graph/run
  identity, snapshots, schema compatibility, bounded SQL, CLI routing,
  HTML/SVG reporting, adapter transaction/lock/recovery paths, and independent
  verification scripts after the `0.21.9` release.
- All 118 entries in the SQL reserved-keyword table were exercised through the
  current native CLI and rejected when used as unquoted projection identifiers.
- Sixty fresh snapshot mutations (truncation, deletion, structural replacement,
  version mismatch, wrong container types, and incomplete events) produced four
  still-valid documents and 56 clean exit-2 rejections with no panic, ICE, or
  partial stdout.
- Fifteen random OpenLineage RunEvents spanning every run state, timezone
  offsets, run/job facets, schema facets, and output facets passed the pinned
  official JSON Schema, Python consumer construction, and lossless CLI
  round-trip.
- No new reproducible correctness defect was confirmed in this coverage pass,
  so no additional product version was created. Remaining watch items are
  platform file metadata preservation for unusual existing destinations and
  database-backed scale beyond the documented in-memory snapshot boundary.

## 2026-12-26 three-pass audit and 0.21.10 remediation

### Pass 1: implementation, invariants, and release reconciliation

- Re-ran the earlier six candidates from the current `main` and reproduced all
  of them: generic CLI read-only replacement exited `2`; a canonical Run UUID
  assigned to two jobs validated as two runs; seven standard/common SQL words
  were accepted; `v0.21.8` had no tag/Release/evidence file while registry
  `0.21.8` remained installable; `v0.21.1`-`v0.21.6` trees lacked their re-added
  documents; and post-publication backup cleanup errors were ignored.
- Traced the writable boundaries through root CLI I/O, the direct MoonFrame
  Parquet API, the adapter staged CLI, and the transaction manifest. Only the
  adapter CLI had a Windows read-only fallback.
- Traced Run identity through normalization, source-event buckets, run lookup,
  status queries, snapshot replay, CLI validation, and snapshot updates. The
  index key included the job, contradicting OpenLineage 2.0.2's documented
  globally unique `runId`.

### Pass 2: new adversarial and fault-injection cases

- Held the manifest-tracked Parquet backup open during a real Windows adapter
  commit. Before remediation the process exited `0`, emitted no warning, removed
  the manifest, and left the hidden backup behind permanently.
- Polled the destination while replacing read-only Adapter CLI outputs and
  observed the Parquet path absent for 20 polling intervals between the backup
  move and stage publication. This confirmed that the README's unconditional
  “readable throughout” claim was too broad.
- Recovered a synthetic legacy uppercase UUID manifest using a lowercase RFC
  9562 spelling. Recovery failed before remediation even on Windows and would
  also miss the filename entirely on case-sensitive hosts.
- Added direct negative SQL probes at the start of an unqualified projection.
  This exposed a second parser gap: the first projection word bypassed the
  reserved-word validator, so even table-listed words such as `SELECT leading`
  were accepted without a dot qualifier.
- Rechecked the 141-word guard against standard/common keyword lists and kept it
  explicitly conservative rather than claiming dialect-wide exhaustiveness.

### Pass 3: candidate consolidation and false-positive control

- Confirmed the global UUID defect at the graph boundary, not in JSON decoding:
  individual events remain schema-valid, while `apply_openlineage_event_checked`
  and every CLI/snapshot ingestion path now reject cross-job reassignment.
- Confirmed cleanup failure is a commit-finalization problem: fixing it requires
  an atomic `published` phase so recovery can distinguish rollback from
  post-commit cleanup. No backup cleanup result remains ignored.
- Treated immutable historical tag trees and withdrawn registry `0.21.8` as
  provenance/documentation defects. They are recorded explicitly in README,
  ACCEPTANCE, and release policy rather than rewriting published history.
- Centralized fixes: canonical global run ownership; checked event ingestion;
  SQL 141-word guard plus first-projection validation; root CLI and direct
  Parquet read-only fallback; UUID-case manifest lookup; published transaction
  phase and visible cleanup warnings/recovery; honest visibility and keyword
  documentation.
- Regression coverage now includes 136 core tests, 11 adapter tests in both
  current-source and published-dependency modes, and 419 executable scenarios.
- Fix commit `a1b328d1aa7a90a2f83a31b4474ae0d78cb9522c` passed the complete
  pre-publication gate once: toolchain minimum, interfaces, release build, fmt,
  strict check, 136 core tests on default/Wasm GC/JS/native, package archive
  extraction and six default/native consumer API tests, CLI/input/snapshot
  matrices, 419-scenario ledger, all graph/chronology/schema/column/report
  oracles and scale guards, OpenLineage 2.0.2 schema plus Python consumer
  reconstruction, current-source adapter module tests, benchmark smoke, and
  `moon package --list`.
- `moon publish --dry-run` and `moon publish` returned server status `200 OK`.
  A clean exact-version consumer installed `404-32/moonlineage@0.21.10`, matched
  all 40 committed root/CLI/adapter file hashes, passed six default/native public
  API tests and all eighteen installed CLI workflows. Current-source and
  published-dependency MoonFrame tests both passed 11/11 on default and native,
  followed by the full CSV/Parquet/OpenLineage, read-only, cleanup-fault,
  UUID-case recovery, published-phase recovery, concurrency, and failure suite.
  Evidence is in
  [release-evidence-0.21.10.json](release-evidence-0.21.10.json).

## 2026-12-26 follow-up three-pass audit and 0.21.11 remediation

### Pass 1: programmatic value and serialization invariants

- Independently checked the public `Json::number(value, repr=...)` surface
  against the claim that admitted programmatic events remain snapshot-replayable.
- Reproduced a new P1/P2 defect: `Json::number(1.0, repr="NaN")` passed the
  programmatic depth validator because it only checked finiteness when `repr`
  was absent. Supply inside a Run facet, `graph.apply` returned `true`, the
  in-memory snapshot stringified `"payload":NaN`, and snapshot text replay then
  failed as invalid JSON. The same gap accepted empty strings, leading zeros,
  incomplete fractions/exponents, hex text, and padded number text.
- Fix: validate every preserved representation against RFC 8259 number grammar
  before admitting it to a decoder, graph, encoder output, or snapshot. Valid
  enormous literals such as `1e400` remain lossless; malformed text is rejected.

### Pass 2: concurrent transaction recovery against a real committing owner

- Built an independent concurrency probe: a large adapter run held the output
  locks after publishing its manifest, while a second process invoked
  `recover <run-id>`.
- Reproduced a new P1 data-loss defect: recovery read the prepared manifest,
  blocked on output locks, then the owner committed both outputs and removed
  the manifest. After acquiring the locks, recovery acted on its stale pre-lock
  snapshot, deleted both newly committed outputs because `existed=false`, and
  only then failed when removing the already-removed manifest. The original run
  had exited `0` with a valid Parquet/event pair; recovery erased it.
- Fix: recovery now acquires locks from the preliminary manifest, re-locates and
  re-reads the manifest only after locking, rejects missing or changed output
  identities without touching files, and performs all path validation and
  rollback/finalization from the fresh locked snapshot.

### Pass 3: forced termination and committed-output presence

- Repeatedly started a Windows read-only CLI replacement and terminated the
  process as soon as the destination path disappeared. Before remediation one
  run left the destination absent with the complete old file hidden under one
  random `.moonlineage-tmp-*` name and the new stage under another; other runs
  left orphaned old backups. The move-aside fallback therefore violated the
  root CLI's interrupted-write availability guarantee because it had no
  manifest/recovery record.
- Fix: generic CLI and direct Parquet publication now clear the Windows
  read-only attribute and retry the direct atomic rename. Repeated kill probes
  observed no destination-missing interval and no leftover random backup.
- Also constructed a syntactically valid `phase: "published"` manifest with both
  committed output paths absent. Recovery previously exited `0`, removed the
  manifest, and reported success despite having no outputs. Published recovery
  now verifies both outputs exist as regular files before deleting any backup or
  manifest and fails while retaining the record otherwise.
- Regression inventory is now 137 core tests, 11 adapter tests, and 421
  executable scenarios, including invalid preserved-number grammar, concurrent
  recovery after commit, missing published-output rejection, and two-platform
  crash-atomic read-only replacement.
- Fix commit `c591184d2696dd695fcf5f5ee56aa88e922f7257` passed the complete
  pre-publication gate once: toolchain minimum, interfaces, release build, fmt,
  strict check, 137 core tests on default/Wasm GC/JS/native, package archive
  extraction and six default/native consumer API tests, CLI/input/snapshot
  matrices, 421-scenario ledger, all graph/chronology/schema/column/report
  oracles and scale guards, OpenLineage 2.0.2 schema plus Python consumer
  reconstruction, current-source adapter tests/E2E including concurrent recovery
  and missing published-output faults, benchmark smoke, and `moon package
  --list`.
- `moon publish --dry-run` and `moon publish` returned `200 OK`. A clean
  exact-version consumer installed `404-32/moonlineage@0.21.11`, matched all 40
  committed file hashes, passed six default/native public API tests and all
  eighteen installed CLI workflows. Current-source and published-dependency
  MoonFrame suites passed 11/11 on default and native, followed by the complete
  CSV/Parquet/OpenLineage, concurrent recovery, published-output presence,
  read-only atomic replacement, cleanup-fault, concurrency, and failure checks.
  Evidence is in
  [release-evidence-0.21.11.json](release-evidence-0.21.11.json).

## Compiler baseline rc3 enforcement (0.21.12)

- The revised contest requirements set `moonc >= 1.0.0-rc3`. CI already used
  rc3, but the repository checker still accepted rc1/rc2 and README/ACCEPTANCE
  advertised rc1. The local audit compiler was also rc1.
- Upgraded the local toolchain to `moon 0.1.20261218` /
  `moonc v1.0.0-rc3`, raised `MIN_PRERELEASE` to 3, updated all failure
  diagnostics, the README badge/install baseline, ACCEPTANCE, proposal,
  roadmap, and nested adapter version.
- Re-ran the complete candidate gate under rc3: strict checks/build/fmt, 137
  core tests on default/Wasm GC/JS/native, package archive and six consumer API
  tests, CLI/input/snapshot matrices, 421 scenarios, all oracles and scale
  guards, OpenLineage 2.0.2/Python consumer checks, current-source adapter
  11/11 on default/native plus E2E, and benchmark smoke.
- Fix commit `b2d80918b535073b5a006338c3a0380e0ad8491b` passed
  `moon publish --dry-run` and `moon publish` (`200 OK`). A clean consumer under
  rc3 installed `404-32/moonlineage@0.21.12`, matched all 40 committed
  root/CLI/adapter file hashes (including the regenerated rc3 `.mbti` headers),
  passed six default/native API tests and all eighteen installed CLI workflows.
  Current-source and published-dependency adapter suites passed 11/11 on
  default/native, followed by the complete E2E fault/recovery suite. Evidence
  is in [release-evidence-0.21.12.json](release-evidence-0.21.12.json).
