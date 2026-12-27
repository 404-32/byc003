# Changelog

## 0.21.12

- Raise the enforced MoonBit compiler baseline from `moonc v1.0.0-rc1` to
  `moonc v1.0.0-rc3`. `scripts/check_toolchain.py` now rejects rc1/rc2 and
  earlier pre-releases.
- Update the README badge, documented tested toolchain (`moon 0.1.20261218` /
  `moonc v1.0.0-rc3`), installation requirement, and acceptance matrix to match
  the revised contest baseline.
- Regenerate package interface headers with the rc3 `moon info` format for the
  root, CLI, and nested MoonFrame adapter packages.
- Re-run the full gate and exact-version consumer verification under rc3 on the
  same 137 core tests, 11 adapter tests, and 421 executable scenarios; update
  the nested adapter dependency to `404-32/moonlineage@0.21.12`.

## 0.21.11

- Validate programmatic `Json::number(..., repr=...)` text against RFC 8259
  number grammar during decoder and graph normalization. Invalid preserved
  representations such as `NaN`, leading zeros, or incomplete exponents are
  rejected before graph state, direct encoding, or snapshot output can become
  invalid JSON.
- Re-read and revalidate the adapter transaction manifest only after recovery
  has acquired the output locks. A concurrent `recover <run-id>` that observed
  an earlier prepared manifest now exits without touching a transaction that
  committed while it was waiting, preventing deletion of newly published
  outputs.
- Require both committed output paths to exist as regular files before a
  `published` manifest is finalized. Missing outputs now retain the recovery
  manifest and fail explicitly instead of reporting successful recovery.
- Replace the generic CLI and direct adapter Parquet move-aside read-only
  fallback with clearing the Windows read-only attribute and retrying the
  direct atomic rename. A hard process termination can no longer leave the
  destination missing while old bytes sit in an unmanifested random temporary
  file; the destination is always the complete old or complete new file.
- Add invalid-number-representation, concurrent recovery, missing published
  output, and read-only replacement regressions. The suite now has 137 core
  tests, 11 adapter tests, and 421 executable scenarios.

## 0.21.10

- Enforce OpenLineage's globally unique Run UUID contract within each graph:
  canonical UUID variants now map to one run owner, reuse of the same Run UUID
  by another job is rejected without mutating state, and CLI validation,
  snapshot creation, snapshot update, and replay report the conflict explicitly.
- Canonicalize RFC 9562 UUID case for adapter transaction manifest lookup and
  recovery, including legacy uppercase manifest names on case-sensitive hosts.
- Add an atomic `published` transaction phase. After both outputs are published,
  backup-cleanup failures are reported as warnings, retain a recoverable
  manifest, and `recover <run-id>` finishes cleanup without rolling committed
  outputs back. Normal successful commits still remove every temporary file.
- Extend Windows read-only replacement beyond the adapter CLI transaction:
  generic CLI atomic outputs and the direct MoonFrame Parquet API use tracked
  same-directory fallback with restore-on-failure and cleanup handling.
- Expand the SQL reserved-keyword guard from 118 to 141 entries, including
  `LEADING`, `TRAILING`, `LATERAL`, `ONLY`, `TABLESAMPLE`, `VARIADIC`, and
  catalog/schema keywords, and reject reserved words in the first unqualified
  projection position as well as qualified columns, aliases, and tables.
- Correct documentation scope: clarify the brief Windows read-only visibility
  window, describe the conservative SQL deny-list without claiming dialect-wide
  completeness, and record why historic `v0.21.1`-`v0.21.6` tags lack re-added
  docs and why registry-only `0.21.8` was superseded rather than promoted.
- Add cross-job UUID, generic CLI/direct adapter read-only replacement,
  transaction UUID-case recovery, published-phase recovery, and live Windows
  backup-cleanup fault regressions. The suite now has 136 core tests, 11 adapter
  tests, and 419 executable scenarios.

## 0.21.9

- Clear the Windows read-only attribute with `attrib.exe -R` before removing
  manifest-tracked old outputs, quarantined rollback files, or stale staging
  files. `0.21.8` could publish a Windows read-only replacement successfully
  but leave the read-only old file at its hidden backup path because ordinary
  deletion preserved the attribute.
- Keep the complete reserved SQL keyword set and read-only replacement
  fallback from `0.21.8`; the adapter end-to-end suite now confirms both output
  publication and complete temporary-file cleanup.

## 0.21.8

- Expand the reserved SQL keyword rejection set to 118 entries for unquoted
  identifiers, covering additional standard and common keywords such as `CHECK`, `COLUMN`,
  `CONSTRAINT`, `SCHEMA`, `PROCEDURE`, `TRIGGER`, `MERGE`, `TRUNCATE`,
  `RETURNING`, `TRANSACTION`, and `PREPARE`.
- Replace existing adapter outputs on Windows even when they carry the
  read-only attribute. The transaction first attempts the normal atomic rename;
  if replacement is blocked, it moves the existing file into its
  manifest-tracked backup, publishes the staged output, and lets normal commit
  cleanup remove the old file. Rollback likewise uses the tracked stage path to
  quarantine a replace-blocked destination before restoring the backup.
- Add reserved-keyword and read-only-output regressions. The formal scenario
  inventory increases to 407 scenarios (column lineage 21, adapter 50).

## 0.21.7

- Make the staged-interruption adapter regression terminate the entire
  `moon run` process tree on POSIX and Windows. Killing only the launcher let
  the Linux adapter child finish publication before recovery was invoked,
  causing the Ubuntu CI verification to fail even though staged recovery
  behavior was correct.
- Keep all `0.21.6` product fixes, tests, and release evidence unchanged; this
  patch aligns the cross-platform verification harness so both Linux and
  Windows execute the same interruption scenario deterministically.

## 0.21.6

- Keep existing MoonFrame adapter outputs visible throughout successful
  replacement. New Parquet and event outputs are fully staged and synced before
  existing files are copied to synced backups and replaced with atomic renames;
  abrupt interruption before publication leaves the old outputs untouched, and
  recovery removes staged files. Transaction manifests remain backward
  compatible with legacy manifests without a `stage` field, and the new
  `run_dataframe_adapter_staged` API keeps logical lineage dataset identity
  separate from the physical staging path.
- Reject common SQL reserved keywords when they appear as unquoted table,
  column, or alias identifiers in column lineage, instead of accepting invalid
  SQL such as `FROM select` or `a.from`.
- Reject unexpected trailing arguments for `demo`, `help`, `--help`, and `-h`
  with exit status 2 and usage output.
- Align mixed-family handling with the OpenLineage 2.0.2 top-level schema:
  preserve schema-valid RunEvent `dataset` extensions and DatasetEvent `run`
  extensions through decode, graph ingestion, CLI round-trip, and snapshots,
  while continuing to reject ambiguous JobEvent/DatasetEvent sibling payloads.
- Make the upstream benchmark query the chain tail so both downstream and
  upstream measurements traverse all generated jobs instead of measuring an
  empty upstream result. Extend DatasetEvent/JobEvent consumer verification to
  reconstruct dataset, job, input, and output facet containers.
- Add adapter visibility/interruption recovery, reserved-SQL, CLI argument, and
  OpenLineage extension regressions. The suite now has 135 core tests and 403
  executable scenarios.

## 0.21.5

- Canonicalize RFC 9562 UUID letter case for standard OpenLineage UUID
  references nested in `ParentRunFacet`, `JobDependenciesRunFacet`, and
  `LineageFacet` when computing source-event buckets, fingerprints, and exact
  equality. Otherwise identical Run, Job, or Dataset events whose only
  difference is a parent, dependency, or explicit-lineage run UUID spelling now
  count as one event, while the stored source event retains its original text.
- Keep opaque custom-facet payloads case-sensitive unless their `_schemaURL`
  identifies one of those standard UUID-bearing facets, and recursively cover
  forwarded standard facets without normalizing unrelated custom properties.
- Add a core regression covering Run, Job, and Dataset event families,
  lossless snapshot replay, and custom-facet non-normalization, plus a CLI
  `validate-json`/`snapshot` regression. The suite now has 134 core tests and
  398 executable scenarios.

## 0.21.4

- Apply the quoted `namespace="..." · name="..."` identity format to plain
  CLI output and diagnostics as well as HTML reports. `impact`, `upstream`,
  `demo`, `status`, target-not-found diagnostics, and schema dataset mismatch
  errors can no longer render `(namespace=a/b, name=c)` and
  `(namespace=a, name=b/c)` as the same `a/b/c` text.
- Share the quote/backslash escaping helper between terminal and HTML
  presentation, preserving control/Bidi escaping, bounded HTML rendering, JSON
  structured identities, and public `qualified_name()` API compatibility.
- Update independent graph/stress/snapshot oracles and release-consumer
  expectations to compare the explicit labels; executable scenario count stays
  at 397 with the CLI scenario renamed to cover both text and HTML output.

## 0.21.3

- Make graph-level RunEvent idempotency honor RFC 9562 UUID case equivalence:
  source-event buckets, fingerprints, and exact equality compare a canonical
  uppercase-to-lowercase run-id view, so an otherwise identical duplicate that
  differs only in UUID letter case is counted once. Stored source events retain
  the first accepted spelling and remain lossless for snapshots and replay.
- Strengthen the mixed-case UUID regression across core graph ingestion,
  `validate-json` de-duplicated counts, `status-json`, and snapshot replay,
  while preserving START and COMPLETE as distinct states. The independent
  chronology oracle now canonicalizes UUID run keys and adds the same mixed-case
  scenario, bringing the executable ledger to 397 scenarios.
- Refresh CLI and Social Preview generated artwork with the current `0.21.3`
  label; no product feature was added in this patch.

## 0.21.2

- Treat UUIDs as case-insensitive run identities for graph and per-job run
  indexes, so START and COMPLETE events using different RFC 9562 letter case
  update one run instead of leaving a phantom active run. Source events and the
  first observed run-id spelling remain unchanged for lossless replay.
- Validate RFC 3339 second `60` after UTC normalization: accept positive leap
  seconds only at `23:59:60 UTC` on the known IERS insertion dates from
  `1972-06-30` through `2016-12-31`, including equivalent local offsets.
  Unknown/future dates and `:60` in ordinary minutes now fail validation
  explicitly. New IERS announcements require updating the documented table.
- Render dataset and job identities in HTML reports as separate
  `namespace="..." · name="..."` fields with quote/backslash escaping. This
  removes the `a/b` namespace plus `c`
  name ambiguities where `(a/b, c)` and `(a, b/c)` previously both displayed as
  `a/b/c`, while preserving HTML/Bidi escaping and bounded rendering.
- Add core and CLI regressions for mixed-case UUID runs, known/illegal leap
  seconds, and unambiguous report labels; update examples, screenshots, and
  adapter leap-second fixtures. The suite now has 133 core tests and 396
  executable scenarios.

## 0.21.1

- Fix exact-release consumer verification on Windows checkouts where Git
  normalizes line endings: compare the installed source bytes against the
  committed `HEAD` Git blob rather than the CRLF working-tree bytes.
- Strengthen `verify_package_archive.py` to compare every packaged MoonBit
  source, generated interface, and manifest with its checkout content after
  newline normalization instead of checking file presence alone.

## 0.21.0

- Reject a new adapter transaction when another valid incomplete transaction
  manifest references either output path, preventing a newer run from being
  overwritten by later recovery of the older transaction. Ignore corrupted or
  filename-mismatched manifests that the recovery command could never address.
- Replace recursive programmatic JSON and `SchemaField` cloning, schema
  encoding, and recursive schema diffing with explicit task stacks. Enforce
  exact encoded depth at graph ingestion and normalize accepted programmatic
  events through the official decoders so every stored event remains snapshot
  replayable. Reject programmatic non-finite JSON numbers while retaining
  exact-text parsed overflowing numbers.
- Replace recursive compact JSON stringification used for event text and
  snapshots with an iterative MoonBit task stack while retaining the official
  scalar serializer and exact numeric-literal spellings. Deep accepted events
  and snapshots now produce the same bytes as the standard serializer without
  risking a call-stack overflow.
- Open adapter and snapshot coordination lock files read-only and expand the
  shard table to 4,096 entries, avoiding write-permission failures on
  read-only lock files and reducing accidental reuse between unrelated paths.
  Reserve coordination-lock, transaction-manifest, and temporary-manifest
  basenames from all CLI output paths, and reject outputs that collide with
  any coordination lock path used by the run.
- Derive adapter and snapshot coordination shards from the canonical real path
  of the output directory rather than the raw output basename. Same-directory
  writes therefore share a lock even when Windows/macOS path aliases differ by
  case or Unicode normalization, preventing concurrent snapshot updates from
  selecting different locks and losing a batch. The conservative directory
  granularity retains the 4,096-shard bound and allows unrelated directories
  to proceed concurrently.
- Recheck adapter and recovery-manifest path identity plus path and handle
  size/mtime before and after reading, and create transaction manifests with
  owner-only permissions.
- Write atomic text outputs through the exclusively reserved file handle
  instead of reopening the temporary path, removing the reservation-to-write
  symlink replacement window.
- Scan NDJSON input incrementally for newline code units instead of allocating
  a split array proportional to every physical line, bounding memory for blank
  line floods.
- Stream the system temporary directory while looking for overlapping
  transaction manifests instead of sorting and materializing every directory
  entry first.
- Validate transaction manifests against the 256-level JSON nesting limit
  before parsing. Corrupt deeply nested manifests are ignored during overlap
  scans and rejected explicitly by `recover`, avoiding unnecessary JSON-tree
  allocation from untrusted temporary files.
- Preserve the original spelling of unquoted SQL identifiers in column-lineage
  reports while resolving keywords, aliases, duplicate outputs, UNION column
  matching, and source identities with ASCII case-insensitive rules.
- Enforce JSON nesting limits for programmatic `Json` decoder inputs using an
  explicit iterative stack (256 levels for events/schema, 258 for snapshots),
  preventing recursive stack overflow outside the text preflight path.
- Read CLI input files through one MoonBit file handle with a shared advisory
  lock, UTF-8 decoding, pre/post realpath and handle/path size and mtime
  checks, and explicit failure if the path is replaced or the file changes
  during the read. Read exactly the validated byte count and decode it
  explicitly instead of `read_all`, so a noncooperating writer that grows the
  file during the read cannot force an allocation past the input limit before
  the post-read size check.
- Apply the same regular-file, size-limit, lock, UTF-8, and stability checks to
  direct MoonFrame adapter-library calls before CSV data is curated or output
  files are created. Read the validated byte count from the locked handle and
  pass the decoded text to MoonFrame's in-memory CSV parser instead of
  reopening the path through `read_csv`, closing the path-swap gap and making
  the 64 MiB allocation bound apply to the adapter's actual read. Preserve
  gzip-magic CSV support explicitly while bounding decompressed bytes to the
  same 64 MiB cap, so compressed input remains usable without allowing a
  decompression bomb.
- Add `validate_openlineage_python_time` and the CLI
  `validate/validate-json --consumer-compatible` mode. Standard RFC 3339 mode
  still accepts year `0000` and leap second `:60`; compatibility mode rejects
  the two values that `openlineage-python 1.55.0` cannot parse.
- Add a CLI adapter transaction manifest in the system temporary directory,
  pre-commit backups for existing Parquet/event outputs, rollback on handled
  failures, and `recover <run-id>` for interrupted transactions. The manifest
  stores resolved paths and is validated before recovery modifies any file.
- Reject adapter transaction paths that collide with the transaction manifest,
  each other across output/backup roles, or with the manifest through
  case/normalization aliases before publication or recovery modifies files.
  Bound and lock manifest reads at 1 MiB, reject oversized or changing
  manifests using the same validated-size `read_exactly` path, and treat empty
  temporary-directory environment variables as unset instead of spilling a
  relative manifest into the working directory.
- Serialize adapter CLI writers that share an output path through ordered,
  sharded exclusive advisory locks in the system temporary directory. Overlapping
  runs with different run IDs now publish complete Parquet/event pairs in a
  deterministic last-writer order instead of mixing files from different runs;
  recovery takes the same locks before rollback.
- Serialize concurrent in-place `snapshot-update` commands with a sharded
  exclusive output lock acquired before reading the base snapshot. Parallel
  writers now merge in sequence without losing earlier updates.
- Acquire the same sharded snapshot-output lock for full `snapshot`
  regeneration, preventing it from racing an in-place `snapshot-update` on the
  same destination.
- Normalize adapter leap-second timestamps only for legacy published parsers
  that report `:60` as the next minute without a sub-second offset. The
  adapter now orders `:60` after `:59` and before the following minute when
  consuming either the published stable library or the current repository
  source.
- Move the standalone adapter dependency from stale `0.14.1` to published
  `0.21.0`, and have its verifier build a temporary MoonBit workspace linking
  current root source and the adapter without making the root package's normal
  builds resolve MoonFrame dependencies. Verify both temporary local-source and
  isolated published-dependency adapter test runs, and add adjacent-second
  leap-boundary coverage.
- Declare `LineageGraph` as a package-private concrete struct exported through
  public methods, which generates an opaque `type LineageGraph` interface. This
  preserves private graph state and removes the newer compiler's
  `pub_struct_all_private` warning under `--deny-warn`.
- Split the MoonBit implementation into focused model, graph storage, ingestion,
  query, event-identity, schema-diff, JSON-helper, URI-validation, decode, and
  encode modules. Split the core blackbox test suite into five domain-oriented
  files, split CLI I/O, presentation, and routing, and separate adapter
  transaction coordination from recovery without changing the 132 public test
  scenarios.
- Use the official MoonBit `pre-release` channel explicitly on Windows and Unix
  instead of the moving nightly channel. Keep the compiler-minimum release
  check, and retain optional `MOONBIT_EXPECTED_VERSION` matching for maintainers
  who need an exact local audit.
- Keep `main` CI runs from cancelling one another on rapid pushes; cancellation
  remains enabled only for non-main pull-request refs, preserving complete
  per-commit acceptance evidence.
- Add the MoonBit-native `report <events.ndjson> <report.html> <namespace>
  <dataset>` workflow. It renders a self-contained HTML/SVG impact report with
  bounded lists, strict HTML escaping, atomic output replacement, input/output
  alias rejection, unknown-target rejection, basename-only deterministic
  source labels, and no runtime network or browser dependency.
- Harden HTML reporting against visual spoofing and entity amplification:
  control and `Bidi_Control` characters become visible `\u{...}` text rather
  than browser-decoded numeric entities; long SVG labels keep the full tooltip
  while truncating visible text; list output is capped; the document enforces a
  no-script/no-network Content-Security-Policy; and an 8 MiB
  pre-render worst-case estimate plus exact post-render byte check reject
  oversized reports before publication. Accept `--snapshot <file> report ...`
  and verify simultaneous report writers leave one complete deterministic file.
- Count both full occurrences of each upstream dataset label in the HTML report
  preflight budget (the SVG tooltip and the HTML list), while retaining the
  one-occurrence count for downstream dataset and job labels. This closes a gap
  where long entity-expandable upstream labels passed the estimate and only
  failed after rendering. The regression uses line-limit-compliant events with
  three such labels and verifies the previous report remains untouched; a
  companion boundary keeps a valid downstream-only report under budget.
- Add package-local CLI documentation so Mooncakes lists command usage, exit
  codes, output limits, snapshots, and offline reports for `cmd/main`.
- Add `scripts/verify_package_archive.py` to generated CI and release checks:
  it extracts the actual `moon package` ZIP, verifies every MoonBit/manifest
  source plus CLI/example docs are present, rejects build/cache/workspace junk
  entries, then runs strict check, 132 tests,
  default+native event report generation, snapshot creation, and
  default+native snapshot-backed reporting from the extracted archive, plus
  five default/native public API tests from a separate local workspace
  consumer.
- Strengthen the exact-release consumer verifier so an installed event report
  must byte-match the packaged example, preserve its graph and CSP, and an
  installed snapshot report must match the same example after normalizing only
  the source basename.
- Add `scripts/verify_report_scale.py`, a release-mode guard that builds a
  10,000-event star lineage graph, generates its bounded 12-node report in
  about one second locally, checks the overflow count and 8 MiB output budget.
- Add `scripts/verify_report_budget_oracle.py`, independent of the MoonBit
  estimator, to generate 30 deterministic mixed graphs with control, Bidi,
  entity-amplifying, and Unicode labels and assert actual HTML bytes never
  exceed the pre-render upper bound. Six oversized upstream cases must be
  rejected by preflight while preserving their previous output files.
- Add a README language-responsibility and source-layout guide, a flow
  diagram, and a reproducible end-to-end CSV-to-Parquet, impact, report,
  snapshot, and breaking-schema case study.
- Record the 2026-12-24 feature-free audit defects, random/differential oracle
  corpus sizes, gate results, and remaining release boundary in `docs/audits.md`.
- Check regular-file kind before opening CLI and adapter-library inputs so an
  accidental FIFO or device path fails without blocking. The descriptor is
  still rechecked after open to preserve race-resistant behavior.
- Reconcile the projected Schema field array with preserved raw facets when
  callers clear it or populate a previously deleted schema facet, preventing
  stale fields from returning in encoded events and snapshots.
- Emit RunEvent/JobEvent `inputs` and `outputs` when a decoded event lacked the
  array but a programmatic caller later added datasets, preserving those
  additions through encoding and snapshots.
- Expand verification to 132 core tests, 10 adapter-module tests, and 393 unique
  scenarios, including mixed-case SQL, programmatic deep JSON, consumer time
  compatibility, stable input rejection, transaction commit/recovery/rollback,
  once-only invalid-UTF-8 and gzip-cap input handling, concurrent same-output
  serialization, concurrent in-place snapshot updates, shared
  `snapshot`/`snapshot-update` output-lock serialization, overlapping stale
  transactions, misnamed/lock-path collisions, read-only lock files,
  Unicode/case output-alias lock serialization,
  programmatic deep schema/facet boundaries, invalid/non-finite programmatic
  metadata, reserved temporary names, streaming transaction scans,
  blank-line floods, manifest path-integrity, size-bound and nesting-depth
  failures, locked input-path replacement detection, HTML report escaping,
  concurrency, bounded rendering, output-budget, snapshot-backed and alias
  rejection cases, and
  case-alias rejection, plus dual temporary-workspace/published-dependency adapter
  resolution and adjacent-second leap ordering.

## 0.20.4

- Preserve an explicitly present empty Schema field `"type": ""` during
  OpenLineage round trips instead of deleting it as though the key had been
  absent. Fields without a `type` key still omit the key.

## 0.20.3

- Reject leading zeros in IPv4-embedded IPv6 literal octets such as
  `[::01.2.3.4]`, matching RFC 3986 `dec-octet` and the independent Python URI
  guard.

## 0.20.2

- Declare the root module's four tested targets explicitly and restrict the
  file-based `cmd/main` package to its actual `wasm + native` filesystem
  backends. The root library remains tested on wasm, wasm-gc, JS, and native,
  while unsupported CLI targets are now rejected by manifest metadata.
- Add a CLI verification guard for both module and command-package target
  declarations.

## 0.20.1

- Deep-copy caller-owned dataset references in `LineageEvent::new`, matching
  the detachment already promised by `with_facets`, decoded events, and graph
  ingestion. Mutating the original schema or facet containers can no longer
  alter an already constructed event.
- Recurse through nested `SchemaField.children` during OpenLineage encoding.
  Programmatically constructed nested schemas now survive round trips, and
  edited or removed nested children replace stale raw facet payloads while
  preserving valid field metadata such as descriptions and ordinal positions.
- Keep same-directory atomic staging paths usable at the Windows max-path
  boundary even when the destination parent is long and the output name is one
  character. Root CLI output and MoonFrame Parquet/event output now retry
  exclusive 1-4 character staging names under constrained paths, and never
  reuse the output name as a staging path.
- Add per-job run membership indexes, use them for `job_status`, and replace
  linear adjacency membership/insertion scans with an increasing-index fast
  path and binary search. Expose `LineageGraph::contains_dataset` for O(1)
  target existence checks.
- Reject unknown dataset targets in the CLI `impact`, `impact-json`,
  `upstream`, and `upstream-json` commands with exit status 2 and no partial
  stdout. Known leaf datasets still return successful empty reports.
- Apply the 1 MiB raw-line limit to whitespace-only physical lines so an
  overlong blank line cannot bypass NDJSON resource enforcement.
- Build independent input/output dataset references for the adapter's START
  and COMPLETE events so direct library callers cannot mutate one event's
  Schema through another even while the nested module stays pinned to the
  previously published MoonLineage dependency.
- Apply the same Parquet destination parent and regular-file preflight to
  direct `run_dataframe_adapter` callers before the CSV is read, matching the
  standalone CLI failure ordering.
- Correct adapter run-time ordering for RFC 3339 leap seconds even while the
  standalone module remains pinned to MoonLineage `0.14.1`, so a completion at
  `:60` is rejected when the start time is the following minute.
- Reject oversized column-lineage SQL files at the 1 MiB read boundary instead
  of loading up to the general 64 MiB input cap before the parser rejects them.
- Escape literal dots and backslashes inside Schema Diff field-name components
  so a top-level field such as `a.b` is distinct from a nested `a.b` path;
  ordinary field paths remain unchanged.
- Order accepted RFC 3339 `:60` leap seconds between `:59` and the following
  minute so a late-ingested leap-second event cannot regress a terminal run.
- Validate URI authorities, ports, userinfo, bracketed IP literals, paths,
  queries, fragments, and percent escapes structurally instead of accepting
  invalid ports, repeated fragments, and unmatched IPv6 brackets.
- Expand verification to 119 core tests, 8 adapter-module tests, and 348 unique
  scenarios, including a 10,000-run shared-job status case, a 10,000-job
  shared-dataset ingestion guard, Windows max-path CLI/adapter outputs,
  unknown-dataset failure, overlong blank-line rejection, and adapter event
  schema isolation, destination preflight, and leap-second metadata ordering.

## 0.20.0

- **Breaking encapsulation fix:** make `LineageGraph` internal fields private and
  deep-copy RunEvent, DatasetEvent, and JobEvent values on ingestion.
  `source_events()` now returns deep-copied views, and public event/dataset
  constructors recursively detach schema fields and facet maps. Callers can no
  longer mutate graph state through their original event containers or through
  a returned source-event view. Use the existing graph query/status/snapshot
  methods for access.
- Move cross-platform path equivalence (`paths_are_equivalent`) and the
  filesystem alias probe into the MoonFrame adapter library. Direct library
  calls to `run_dataframe_adapter(input, input, ...)` now fail before reading or
  replacing the CSV, instead of only being protected by the CLI wrapper.
- Reject destructive in-place snapshot misuse: `snapshot` refuses to replace
  its NDJSON input, `snapshot-update` refuses to replace its events input, and
  `snapshot-update` rejects identical or realpath-equivalent base-snapshot and
  events inputs. Relative aliases are covered, while deliberate base-snapshot
  in-place updates remain supported.
- Correct both `moon.mod` and package manifests so the standalone MoonFrame
  adapter declares only `wasm`/`native`, matching its async filesystem backend.
  The portable root MoonLineage library remains four-target tested.
- Add the 113th core regression covering Run/Dataset/Job event and DatasetRef
  alias isolation, a fifth adapter module test for direct library path
  collisions, three snapshot path-safety CLI scenarios, and a fifth exact
  consumer public API test. Expand the formal scenario ledger to 337.

## 0.19.14

- Preserve filesystem alias detection at near-limit destination path lengths:
  when an isolated probe directory would exceed the OS path limit, reserve the
  otherwise-nonexistent first output exclusively for an instant, query the
  second path, and remove the placeholder before continuing. Add a near-limit
  Windows case-alias regression.

## 0.19.13

- Run the nonexistent-output filesystem alias probe on every platform instead
  of only Windows. Linux case-sensitive filesystems still allow distinct names,
  while Windows and default macOS case-insensitive or normalization-insensitive
  filesystems reject the actual aliases before any output is created.

## 0.19.12

- Correct the standalone MoonFrame adapter module's `supported_targets` to
  `wasm` and `native`, matching its production async filesystem dependency.
  The portable root MoonLineage package remains supported and tested on
  default, Wasm GC, JS, and native targets. No runtime behavior changed from
  0.19.11.

## 0.19.11

- Fix a destructive Windows path-alias defect: Unicode case-only output aliases
  such as `Ä.parquet` and `ä.parquet` were treated as distinct because path
  identity normalization only changed ASCII letters. Both files then resolved
  to one NTFS directory entry and lineage NDJSON replaced the Parquet output
  while the command returned success.
- Confirm two nonexistent Windows output paths through an isolated
  same-directory filesystem probe instead of relying on an approximate Unicode
  case table. This rejects aliases the OS collapses (`Ä.parquet`/`ä.parquet`)
  while preserving distinct names such as `K.parquet`/`K.parquet`. Add a
  Windows Unicode case-alias regression that requires exit status `2`, zero
  writes, and an explicit distinct-path diagnostic.
- Apply the short-prefix staging name to the adapter's lineage event output as
  well as Parquet output; near-limit filename tests now cover both destinations.
  Expand the formal ledger to 333 scenarios.
## 0.19.10

- Replace destination-name-derived staging paths with short fixed-prefix
  temporary names in the destination directory. Near-limit valid output
  basenames no longer fail because an atomic suffix would exceed a filesystem
  component or legacy Windows path limit.
- Add CLI and adapter regressions for near-limit output basenames, verify no
  short staging file remains, and expand the formal ledger to 332 scenarios.

## 0.19.9

- Fix a destructive hardlink alias defect in the MoonFrame adapter: when the
  CSV input and Parquet destination were two hardlinks to the same inode,
  writing the destination overwrote the CSV and still emitted success events.
  Parquet output is now written to an exclusively reserved same-directory
  temporary path, reopened for shape validation, then atomically renamed over
  the destination. The input inode is never modified, and failed writes do not
  leave a partial destination.
- Expose the adapter workflow as `async fn run_dataframe_adapter` so its
  filesystem publication uses the same atomic filesystem backend as the CLI.
  Add an independent hardlink regression that verifies the CSV bytes remain
  unchanged, the output is detached with a valid Parquet header, lineage events
  are present, and no staging file remains.
- Expand the formal scenario ledger to 330 scenarios.

## 0.19.8

- Replace quadratic column-lineage alias, output-name, source-table, and
  `UNION ALL` source scans with hash indexes. A valid query with 80,000
  projections, a 20,000-JOIN chain, or 28,000 union branches now completes in
  linear time; add `scripts/verify_column_scale.py` with a combined scale guard
  and expand the generated independent SQL oracle from 12 to 20 multi-branch,
  multi-join scenarios.
- Add private per-job dataset membership indexes so events that fan in tens of
  thousands of distinct datasets no longer re-scan every existing input/output.
  A two-event 52,000-dataset workload drops from several seconds to roughly one
  second locally; add `scripts/verify_graph_ingest_scale.py` with high-fanin and
  duplicate-dataset scenarios.
- Escape untrusted control, line-separator, and complete Unicode `Bidi_Control`
  characters in CLI error diagnostics, human-readable labels, adapter errors,
  and machine-readable JSON string values. JSON values use standards-compliant
  `\uXXXX` escapes inside strings without changing parsed values or structural
  indentation.
- Validate SchemaDatasetFacet `ordinal_position` with exact canonical decimal
  integer semantics instead of a rounded `Double`: reject
  `9007199254740992.5`, accept decimal integers such as `1.2e1`, `-0.0`, and
  `1e400`, and preserve invalid-input diagnostics.
- Reject a top-level `dataset` member in direct RunEvent decoders as well as the
  event-family dispatcher, restoring one mixed-family policy across public
  decoding APIs.
- Add a fourth MoonFrame adapter module test with nullable key and non-key
  columns, proving key-null rows are removed while retained rows and the
  remaining non-key null survive CSV-to-Parquet round trips.
- Add two core regressions (112 total), extend the installed-release consumer to
  four public API tests, and expand the formal scenario ledger from 311 to 329
  executable scenarios.

## 0.19.7

- Correct the 0.19.6 release-note wording: the added 110th regression is a
  core black-box API test, not a white-box test. No runtime behavior changed.

## 0.19.6

- Fix exact numeric deduplication when a parsed JSON number overflows or
  underflows `Double`. Parsed literals with preserved representations now
  compare by exact canonical decimal text, so `1e400` and `2e400` stay
  distinct and equivalent spellings such as `10e399` or a huge fractional
  mantissa still collapse safely.
- Add a 110th core black-box regression and extend the CLI and decimal-scale
  audits to cover overflowing `Double` approximations without weakening the
  900,000-digit linear-time guard.

## 0.19.5

- Replace quadratic arbitrary-precision decimal exponent parsing with linear
  signed decimal string add/subtract normalization. A valid event containing
  a 900,000-digit exponent drops from about 7.35 seconds to about 0.69 seconds
  locally, and the new package no longer imports `core/string` or
  `core/bigint` for this path.
- Add `verify_decimal_scale.py`: two mathematically equal 900,000-digit
  exponents must canonicalize and de-duplicate under a 6-second guard.
  Expand the formal ledger to 311 executable scenarios.

## 0.19.4

- Fix a data-loss precision defect in event deduplication: JSON integers beyond
  the exact `Double` range (for example `9007199254740992` versus
  `9007199254740993`) evaluated equal and one event was dropped from snapshots.
- Canonicalize JSON numbers by exact decimal value, using arbitrary-precision
  exponent arithmetic. Equal spellings such as `120`/`120.0` and
  `1e20`/`100000000000000000000` still de-duplicate, while adjacent large
  integers and underflowing `1e-400` versus `0` remain distinct.
- Hash the canonical exact number and confirm duplicate candidates with an
  exact recursive JSON comparator. Add a 109th core test and CLI scenario,
  expanding the formal ledger to 310 executable scenarios.

## 0.19.3

- Document the MoonBit Windows toolchain path-length prerequisite discovered
  while verifying the nested adapter from a deeply installed `.mooncakes`
  path: short checkout/temporary paths are required for reliable native builds.
- Correct the maturity audit date range to include the 2026-12-19 hardening
  pass.

## 0.19.2

- Add `verify_snapshot_workflow.py`, an independent oracle that generates six
  deterministic DAG/cyclic graphs, splits each event stream into two parts,
  snapshots the first, merges the second with `snapshot-update`, and checks 36
  downstream/upstream query pairs plus static status and lossless merged event
  order.
- Expand the formal executable scenario ledger from 261 to 309 scenarios and
  run the new snapshot workflow oracle in Windows/Linux CI.

## 0.19.1

- Fix the installed-release consumer verifier's snapshot query: it queried
  downstream impact from the final fraud model while expecting the upstream
  source dataset. It now exercises snapshot-backed `upstream` correctly.
- Publish the corrected verifier so the registry archive and `main` remain
  identical.

## 0.19.0

- Add explicit snapshot-backed queries: `--snapshot <snapshot.json>` now feeds
  `impact`, `impact-json`, `upstream`, `upstream-json`, `status`, and
  `status-json`, producing the same output as NDJSON queries.
- Add `snapshot-update <snapshot.json> <events.ndjson> <output.json>` for
  idempotent cumulative snapshots. It enforces the combined unique-event limit,
  preserves the prior destination on failure, writes atomically, and rejects an
  oversized merged output before publication.
- Replace quadratic same-bucket duplicate scans with an order-independent
  structural JSON fingerprint plus exact deep-equality confirmation. A
  15.7 MB same-timestamp/same-run case with 1,000 shared schema fields drops
  from about 32.5 seconds to under 4 seconds locally.
- Add `verify_dedup_scale.py` and `verify_snapshot_budget.py`, expand the
  exact-install consumer verifier to snapshot queries and updates, and add a
  108th core test for key-order/numeric-spelling-neutral dedup. The formal
  ledger now contains 261 executable scenarios.

## 0.18.8

- Fix snapshot self-roundtrip at combined scale limits. A valid 16.7 MB,
  10,000-event NDJSON file produced an indented 80.9 MB snapshot, which the
  replay file-size guard then rejected.
- Emit compact snapshot JSON instead of indentation-expanded JSON, preserve
  every parsed numeric literal spelling through `preserve_number_repr`, and
  allow a 64 KiB envelope/separator margin above the 64 MiB event input cap.
- Add compact-budget, numeric-literal preservation, and oversized-snapshot
  regressions. The core suite now has 107 tests and the formal ledger contains
  253 executable scenarios.

## 0.18.7

- Fix snapshot replay rejecting a maximum-depth event accepted by the normal
  decoder. The snapshot envelope adds one root object and one `events` array,
  so a 256-level event produced a 258-level snapshot that the old 256-level
  snapshot preflight rejected.
- Add `MAX_SNAPSHOT_JSON_NESTING_DEPTH = 258` and a dedicated snapshot nesting
  preflight shared by the library and CLI. Normal event/schema text stays
  bounded at 256 levels.
- Add library and CLI regressions for snapshotting and replaying a 256-level
  event, plus a 259-level snapshot rejection boundary. The core suite now has
  106 tests and the formal ledger contains 251 executable scenarios.

## 0.18.6

- Add repository-wide `.gitattributes` line-ending policy (`* text=auto
  eol=lf`) so Windows checkouts, shell/Python scripts, and Linux CI share the
  same LF content and future commits do not emit mixed line-ending warnings.

## 0.18.5

- Fix public-API aliasing: mutable input/output arrays and facet maps passed to
  event and dataset constructors could be mutated after graph ingestion,
  changing snapshot output while materialized graph indexes retained the old
  state. Public constructors now detach those inputs.
- Detach caller-owned facet and extension JSON passed to the parsed-JSON
  decoders as well as the text entry points.
- Deep-copy nested JSON in encoded and snapshot results so callers cannot
  mutate internal event facets or extensions through a returned JSON tree.
- Add two core regression tests (105 total) covering constructor input
  mutation, parsed-JSON decoder mutation, nested facet mutation, and
  returned-JSON mutation.

## 0.18.4

- Fix a raw-line limit bypass: NDJSON line length was measured after trimming
  surrounding whitespace, so a line above 1 MiB containing one small valid
  event could pass. Byte limits now apply to the original line, matching the
  documented 1 MiB boundary; the CR in a CRLF terminator does not count.
- Add a whitespace-padded line regression to the input matrix. Expand the
  exact-line checks to both LF and CRLF. Expand the formal ledger to 250
  unique executable scenarios.

## 0.18.3

- Close a verification gap: the MoonFrame adapter documentation claimed native
  module tests when a platform C compiler is available, but the automated
  module verifier only ran the default target.
- Run the nested adapter module's three tests and one full CSV-to-Parquet
  CLI workflow on the native target in Windows/Linux CI in addition to the
  default target, and expand the formal ledger to 249 unique executable
  scenarios.

## 0.18.2

- Fix a MoonFrame adapter data-loss defect: when two not-yet-created output
  paths referred to the same file through `..`, parent-directory aliases, or
  ASCII case differences on Windows, the Parquet output could be overwritten
  by the lineage NDJSON file.
- Canonicalize destination identities through existing parents, fold case only
  on Windows, and preflight destination parent directories and file kinds
  before reading or writing data. Event-write errors now produce a clean exit
  code `2` diagnostic.
- Add end-to-end regressions for not-yet-created leaf aliases, Windows case
  aliases, missing event parents, and missing Parquet parents. Expand the
  formal ledger to 247 unique executable scenarios.

## 0.18.1

- Fix a scale defect in valid wide schemas: duplicate-field detection,
  round-trip field metadata lookup, and recursive compatibility diffing used
  quadratic scans. A 640 KiB event with 20,000 fields took about 16 seconds to
  round-trip locally and now completes in well under one second.
- Replace those scans with hash indexes while preserving deterministic output
  order, matching semantics for nested fields, and retained field metadata.
- Add `scripts/verify_schema_scale.py`: a 30,000-field fixture kept below the
  1 MiB event-line limit verifies release CLI validation, lossless round-trip,
  no-op compatibility, and clean duplicate rejection with a 20-second guard.
- Expand the formal ledger to 244 unique executable scenarios.

## 0.18.0

- Add `validate-json` with schema `moonlineage.validation-report.v1`. It reports
  accepted input events separately from deduplicated RunEvents, jobs, and
  datasets, and emits no partial JSON on invalid input.
- Add `MAX_COLUMN_LINEAGE_SQL_BYTES = 1 MiB` and reject oversized SQL before
  tokenization using UTF-8 byte counting, closing token/memory amplification
  through the 64 MiB file limit. The core suite now has 100+ tests (103 total).
- Validate optional `_producer`, `_schemaURL`, and `_deleted` metadata in bare
  `fields` and nested `facets.schema` shorthand inputs without breaking the
  metadata-free shorthand form.
- Switch the full input matrix and medium-scale stress verifier to release
  execution by default (with `--debug` retained for the input matrix). The
  51-case matrix drops from roughly six minutes to about 13 seconds locally.
- Extend the chronology oracle to compare both text and `status-json` outputs
  for all 41 scenarios, and add a 10,000-job linear graph to release-mode CI
  stress verification against the independent oracle.
- Expand the formal ledger to 241 unique executable scenarios.

## 0.17.0

- Audit finding: deeply nested JSON around 2,000 levels crashed the Wasm
  runtime with an uncaught RangeError. Add `MAX_JSON_NESTING_DEPTH = 256` and
  `validate_json_nesting`, and run the pre-parse guard for OpenLineage events,
  schema documents, snapshot replay, and CLI schema/snapshot loading.
- Add exact-depth boundary regressions: a valid 255/256-level structure is
  accepted while deeper Schema, event, and snapshot inputs exit with status 2
  and an actionable limit diagnostic.
- Extend Windows/Linux CI with native core tests and a native CLI demo; extend
  exact-version release consumption with 3 native public API tests while
  retaining all 13 installed CLI workflows.
- Harden MoonFrame adapter path collision checks with `realpath`, rejecting
  relative aliases such as `../data/orders.csv` that point at the CSV input
  before any output is written.
- Expand the core suite to 99 tests and the de-duplicated executable scenario
  ledger to 236 scenarios (13 adapter scenarios, 35 CLI scenarios, and 51
  input/resource scenarios).

## 0.16.0

- Track each run's latest event and lifecycle-bearing event independently, so
  an out-of-order START or COMPLETE arriving after a newer OTHER metadata event
  still establishes the correct lifecycle without rewriting the latest event.
- Fix proleptic Gregorian civil-day conversion for year 0000 leap day, with
  out-of-order chronology regressions and an independent 41-scenario
  chronology oracle covering random years, time zones, and fractional seconds.
- Replace linear graph lookups and deduplication scans with length-prefixed
  event/job/run/dataset indexes, sorted adjacency lists, and map-backed graph
  traversal. Preserve deterministic job insertion order, including late edges.
- Add machine-readable `impact-json`, `upstream-json`, and `status-json` CLI
  commands, public DatasetId/JobId namespace/name accessors, and a reusable
  `decode_schema_json` entry point that avoids parsing CLI schema files twice.
- Correct `validate` to report accepted input event count instead of the
  post-deduplication graph count, and build large `roundtrip` output with a
  StringBuilder instead of quadratic immutable-string concatenation.
- Create atomic-output temporary files exclusively before writing, so a name
  collision fails without truncating another writer's staging file.
- Escape C1 controls, Unicode line separators, and bidi formatting characters
  in human-readable CLI labels in addition to ASCII controls.
- Add independent schema (20), generated column-lineage (12), snapshot matrix
  (12), graph stress (4), and expanded chronology (41) oracles, plus ordered
  self-loop graph oracle checks. Expand the core suite to 98 tests and the
  de-duplicated executable scenario ledger to 231 scenarios.
- Make the reproducible graph benchmark default to release execution, record
  the selected profile, and retain `--debug` for local diagnostics.

## 0.15.0

- Make repeated DatasetEvent and JobEvent ingestion idempotent, so exact static
  event duplicates do not inflate snapshot history or replay counts.
- Return a defensive copy from `LineageGraph::source_events`; callers can no
  longer mutate internal snapshot state through the returned array.
- Report a JobEvent-only static job as known with `unknown` lifecycle, zero
  active runs, and no invented current run; unknown job IDs still return `None`.
- Enforce the 1 MiB CLI event-line limit using UTF-8 bytes before JSON parsing,
  with exact 1 MiB acceptance and multibyte rejection regressions.
- Apply the 10,000-event CLI limit to snapshot replay as well as NDJSON input,
  closing the snapshot replay bypass; exact 10,000-event acceptance and
  10,001-event rejection are both covered.
- Require regular files before applying the 64 MiB CLI and adapter input limit,
  with directory-input regressions that fail before reading or creating output.
- Escape control characters in human-readable CLI dataset/job labels so
  untrusted lineage names cannot inject terminal escapes or forge report lines.
- Validate producer and facet URIs against RFC 3986 scheme, character, and
  percent-escape rules. Strengthen the independent OpenLineage verifier so
  URI and RFC 3339 format guards cannot be silently disabled by missing
  optional `jsonschema` plugins.
- Reject SchemaDatasetFacet field `description` values that are not strings
  and `ordinal_position` values that are not finite integers.
- Validate JobFacet/DatasetFacet `_deleted` as boolean, keep deleted schema
  facets lossless without projecting stale fields as active, and reject deleted
  schemas in `decode_schema_text`/`schema-check` instead of inferring removals.
- Add explicit MoonFrame adapter run metadata arguments and fail before writing
  outputs on duplicate paths, invalid run IDs or timestamps, or inverted time
  ranges. Move run-metadata validation into the public adapter SDK so direct
  library callers also fail before reading or writing data. Pin the adapter
  example to the published MoonLineage `0.14.1`.
- Expand the core suite to 92 tests, the MoonFrame adapter module to 3 tests,
  and the de-duplicated executable scenario ledger to 136 scenarios.
- Strengthen exact-version release verification with a second public API test
  for static-event idempotency, static job status, and defensive source-event
  copies, plus execution of every documented installed CLI workflow from the
  freshly installed package archive.

## 0.14.1

- Add a formal scenario ledger derived from the actual verifier suites.
  De-duplicated inventory: 113 scenarios across CLI, malformed inputs,
  graph oracles, column lineage, and the MoonFrame adapter.

## 0.14.0

- Add sixteen core regressions covering every documented SQL rejection class
  and nested schema reordering, nullability, parent removal, and duplicate
  children. The core suite reaches the 80-test maturity threshold.

## 0.13.1

- Add full OpenLineage dataset fixtures and CLI exit-code checks for recursive
  nested schema type changes and additions.

## 0.13.0

- Extend bounded SQL lineage to multiple `INNER JOIN`s and `AND`-joined
  equality conditions, while still rejecting unknown aliases and unsupported
  join syntax.
- Add core and independent CLI scenarios for three-table joins and duplicate
  aliases across joins; the core suite now has 64 tests.

## 0.12.0

- Decode nested SchemaDatasetFacet fields into recursive `SchemaField`
  children while preserving their original metadata on round trips.
- Compare nested fields recursively with dotted paths such as
  `address.geo.lng`, reporting nested additions, removals, and type changes.
- Add nested compatibility regression tests; the core suite now has 62 tests.

## 0.11.1

- Add ten more core regression tests for self-loops, deterministic
  deduplication, schema reordering/additive policy, unknown runs, duplicate
  snapshot events, schema-bearing DatasetEvents, empty JobEvent arrays, and
  schemaURL family isolation. The core suite now has 60 tests.

## 0.11.0

- Add ten core regression tests covering absent nullability, static event
  graph updates, source/sink jobs without edges, unknown queries, duplicate
  snapshot keys, SQL semicolon bounds, and unsupported identifiers.
- Enforce a 1 MiB event/line limit and a 10,000-event CLI limit before parsing.
- Use timestamp-plus-random temporary names for atomic CLI and adapter output,
  with a concurrent multi-process snapshot regression.
- Upgrade GitHub Actions to checkout v5 and setup-python v6, restrict token
  permissions, cancel superseded runs, and enforce a 30-minute job timeout.

## 0.10.2

- Apply the Windows Git OpenSSL backend to exact release verification so fresh
  consumer installation does not depend on local registry cache.

## 0.10.1

- Internal project documentation cleanup.

## 0.10.0

- Add a schemaURL-first OpenLineage event-family dispatcher so malformed
  RunEvents do not fall back to JobEvent decoding and report misleading errors.
- Add an independent matrix of 34 malformed RunEvent cases plus one valid
  baseline, with field-specific exit-code and diagnostic checks.
- Write round-trip and snapshot outputs through a synced temporary file and
  atomic replacement, cleaning temporary files on failure.

## 0.9.1

- Retry the Windows MoonBit installer with explicit diagnostics and verify
  `moon.exe` before continuing CI.
- Resolve external MoonFrame dependencies through a retry-aware CI driver.
- Use Git OpenSSL only on Windows for the Mooncakes index and force UTF-8 CI
  output so ambiguous platform failures produce actionable annotations.

## 0.9.0

- Add a runnable MoonFrame `0.10.0` adapter for CSV input, column cleanup,
  Parquet output/reopen, and schema-aware START/COMPLETE lineage.
- Add MoonFrame success and missing-column failure tests.
- Validate adapter events against OpenLineage `2.0.2` and reconstruct the
  COMPLETE event through `openlineage-python 1.55.0`.
- Make the Windows MoonBit installer retry with explicit diagnostics before
  failing the CI job.

## 0.8.1

- Make exact-release verification discover every root MoonBit source file and
  the CLI sources automatically instead of relying on a stale fixed list.

## 0.8.0

- Add a bounded SQL column-lineage parser for direct references, aliases, one
  equality-based `INNER JOIN`, and matching `UNION ALL` branches.
- Reject CTEs, subqueries, functions, window expressions, star projection,
  ambiguous columns, duplicate outputs, and outer joins explicitly.
- Add `column-lineage`, a runnable SQL example, and CLI success/failure tests.

## 0.7.4

- Make malformed JSON, root-type, duplicate-key, date, UUID, schema-URL, array,
  event-state, mixed-family, and invalid UTF-8 cases permanent CI regressions.
- Measure upstream and downstream graph queries separately in the benchmark.

## 0.7.3

- Reject empty and whitespace-only event files instead of reporting a valid
  zero-event graph.
- Add a CLI regression test for silent empty-input success.

## 0.7.2

- Reject CLI input files above 64 MiB before reading them.
- Add a sparse 64 MiB boundary regression test with an actionable error.

## 0.7.1

- Add a reproducible release verifier that installs the exact Mooncakes version
  into a clean consumer and runs a public graph-query test.
- Compare critical installed source hashes with the clean Git checkout.

## 0.7.0

- Correct impact analysis so downstream jobs require an affected input; an
  unrelated job that only produces the same downstream dataset is excluded.
- Correct upstream analysis so jobs require an affected output; sibling
  consumers of a shared upstream dataset are excluded.
- Add the `upstream` CLI query for upstream datasets and producing jobs.
- Add an independent Python oracle with deterministic DAG and cyclic graphs.
- Add a reproducible end-to-end graph benchmark with hardware and size reporting.
- Add regression tests for multi-producer and sibling-branch false positives.

## 0.6.1

- Reject schema comparisons between different complete dataset identities
  instead of producing a misleading compatibility result.

## 0.6.0

- Add `moonlineage.schema-compatibility.v1` machine-readable reports.
- Classify additions, removals, type changes, and explicit nullability changes.
- Add the `schema-check` CLI command with exit code `3` for breaking changes.
- Reject duplicate schema fields and datasets without schema facets instead of
  treating unknown schema state as an empty schema.
- Add compatible, warning, breaking, malformed-input, and duplicate-field
  process-level regression tests.

## 0.5.0

- Add versioned graph snapshots containing accepted source events in order.
- Add deterministic replay across RunEvent, DatasetEvent, and JobEvent.
- Reject incompatible snapshot versions and invalid nested events with paths.
- Add CLI `snapshot` and `replay` workflows.
- Add replay equality, corruption, and process-level CLI regression tests.

## 0.4.1

- Correct the library example to handle `Result` explicitly.
- Verify the published package from a fresh external MoonBit consumer.

## 0.4.0

- Add lossless parsing and serialization for DatasetEvent and JobEvent.
- Enforce event-family-specific schema URLs and reject ambiguous payloads.
- Preserve event, job, and dataset extensions for all core event families.
- Apply static JobEvent inputs/outputs and DatasetEvent metadata to the graph.
- Add official-schema and `openlineage-python 1.55.0` verification for
  DatasetEvent and JobEvent.

## 0.3.0

- Add UTC-normalized event chronology with deterministic ingestion-order ties.
- Add per-run lifecycle tracking and multi-run job status queries.
- Prevent stale out-of-order events from regressing current job state.
- Preserve terminal lifecycle state across metadata-only OTHER events.
- Add the `status` CLI command and event-semantics documentation.
- Add regression tests for out-of-order completion, concurrent runs, timezone
  equivalence, tie-breaking, metadata events, ABORT, and FAIL.

## 0.2.2

- Enforce the MoonBit `1.0.0-rc1` compiler minimum in CI.
- Add an explicit release build to CI.
- Add end-to-end CLI verification for success output, validation failures,
  unknown commands, help, impact queries, and round trips.
- Make validation, round-trip, and impact failures return nonzero exit codes
  with diagnostics on stderr.
- Add an acceptance matrix mapped to the contest's nine final requirements.
- Make MoonLineage installation and source-build steps explicit in the README.

## 0.2.1

- Retain repeated RUNNING and OTHER events from the same run when their
  payloads differ.
- Preserve the difference between an absent SchemaField nullability and an
  explicit `false` value.
- Validate RunEvent timestamps as RFC 3339 calendar datetimes with timezone.
- Reject unsupported RunEvent and SchemaDatasetFacet versions explicitly.
- Add cross-target tests for the pure MoonBit core on wasm-gc and JS.
- Expand interoperability coverage to Run and Job extension properties.

## 0.2.0

- Pin compatibility to OpenLineage `2.0.2` and SchemaDatasetFacet `1.2.0`.
- Add required event and facet metadata validation.
- Preserve Run, Job, Dataset, Input, and Output facets.
- Add lossless RunEvent round-trip verification through official
  `openlineage-python 1.55.0`.

## 0.1.0

- Initial RunEvent parser, lineage graph, impact queries, and CLI.
