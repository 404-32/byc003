# MoonFrame CSV-to-Parquet adapter

## Purpose

`examples/moonframe-adapter` is a standalone MoonBit module that demonstrates a
real data-pipeline workflow using both MoonFrame and MoonLineage:

1. read source orders from CSV;
2. drop rows missing `order_id` or `amount`;
3. select the curated order columns;
4. write a Parquet dataset;
5. reopen that Parquet dataset and verify its shape;
6. emit START and COMPLETE OpenLineage RunEvents with schema facets.

MoonFrame is pinned to `0.10.0` in the standalone module. MoonLineage is
declared as `404-32/moonlineage@0.21.11`. To prevent adapter changes from
silently bypassing the library under review without making root builds depend
on MoonFrame, the module verifier copies the repository into a temporary
workspace mapping the adapter to current local source. It also copies the
adapter into an isolated temporary project and runs the same tests through the
published `0.21.11` dependency, preserving both checks.

## Run

```bash
cd examples/moonframe-adapter
moon update
moon test
moon run cmd/main -- \
  data/orders.csv \
  _build/orders.parquet \
  _build/orders.events.ndjson
```

Pass `[run-id start-time complete-time]` after the three paths to record the
actual scheduler run identity and RFC 3339 timestamps:

```bash
moon run cmd/main -- \
  data/orders.csv _build/orders.parquet _build/orders.events.ndjson \
  11111111-2222-4333-8444-555555555555 \
  2026-12-15T22:55:00+08:00 2026-12-15T15:56:00Z
```

Expected summary:

```text
adapter: 4 input rows, 4 output rows, 4 columns
```

The adapter writes two NDJSON events with one shared run ID. COMPLETE contains
the input and output datasets; both datasets carry SchemaDatasetFacets built
from MoonFrame's schema.

## Verification

```bash
python scripts/verify_moonframe_adapter.py
```

The verifier checks the Parquet magic bytes, event order and shared run ID,
input/output schema fields, lossless event round trips, official OpenLineage
`2.0.2` validation, and reconstruction through `openlineage-python 1.55.0`.
Error diagnostics escape untrusted control and bidirectional formatting
characters so hostile paths cannot inject terminal sequences or forge lines.

The CLI requires a regular input file, rejects inputs above 64 MiB before
MoonFrame reads them, and exits with a diagnostic when the input is a directory
or another special file. Both the library and CLI open the CSV once, acquire a
shared advisory lock, read exactly the validated byte count, strictly decode
UTF-8, check path and handle size/mtime plus realpath before and after reading,
and fail if the
source changes during the read. The decoded text goes to MoonFrame's
`parse_csv_str` in memory instead of reopening the path, so the locked handle
and 64 MiB allocation bound cover the actual CSV read. Gzip-magic content is
decompressed with the same 64 MiB output cap before UTF-8 decoding, preserving
compressed CSV support without permitting an unbounded expansion. Parquet and
lineage event files are each fully staged through uniquely named short-prefix
same-directory staging files, synced, and only then published with atomic
replacement, so near-limit output basenames remain usable.
At the Windows max-path boundary, including long parent directories with
one-character output names, the library and CLI choose exclusive 1-4 character
base36 staging names, retry collisions, and never use an output path itself as
staging.

It also rejects identical or realpath-equivalent input/Parquet/event paths,
including existing relative aliases such as `../data/orders.csv`,
not-yet-created output aliases through `..`, and OS-equivalent aliases discovered
by a same-directory probe. On Windows and default macOS filesystems this covers
case and normalization aliases such as `Ä.parquet`/`ä.parquet`; Linux
case-sensitive filesystems still allow those as distinct names. When a
near-limit destination cannot fit an isolated probe component, the checker
exclusively reserves the nonexistent first destination for an instant, queries
the second name through the OS, and removes the placeholder before validation
or data work.
Destination parent directories must already exist as directories, and existing
destinations must be regular files, before data work begins. Invalid run IDs or
timestamps and a completion time that precedes the start time also fail before
creating outputs. The public `validate_run_metadata`, `paths_are_equivalent`,
async `run_dataframe_adapter`, and `run_dataframe_adapter_staged` APIs enforce
the same metadata, path, and destination-parent/regular-file contracts for
direct library callers; the staged API keeps lineage dataset identity on the
logical output path while writing to a distinct physical staging path;
identical or OS-equivalent input/output paths fail before CSV data is read.
On Windows, direct `run_dataframe_adapter` publication also handles an existing
read-only Parquet destination by clearing the read-only attribute and retrying
the direct atomic rename, preserving the complete old file if that retry fails.
Run-time ordering resolves known RFC 3339 `:60` leap seconds between `:59` and
the next minute for both legacy published parsers and the current normalized
parser. The same known-IERS-date policy and illegal-minute rejection described
in [event semantics](event-semantics.md) apply to adapter run metadata.
Parquet staging prevents a hardlink alias to the CSV input
from overwriting that input under the output name; atomic replacement detaches
the output directory entry from the input inode.

The CLI coordinates the two final outputs with a transaction manifest in the
system temporary directory. Both new outputs are fully prepared in
same-directory staging files before existing outputs are copied to synced
backups; existing outputs therefore remain visible and readable throughout
generation, and each publication step atomically replaces one output with its
completed stage. On Windows, if an existing read-only output blocks the direct
rename, the transaction moves it into its manifest-tracked backup, publishes
the staged file, and cleans the backup after commit; rollback quarantines a
replace-blocked destination through its tracked stage path before restoring.
That fallback has a brief path-absence window between the two renames, unlike a
direct atomic replacement over a writable file. Handled failures restore any
replaced output automatically.
After both outputs publish, the manifest is atomically rewritten with
`phase: "published"` before backup cleanup. A cleanup failure is reported as an
adapter warning, retains that published manifest, and `recover <run-id>` only
finishes cleanup while keeping the committed outputs. Prepared manifests still
roll back to the previous pair. RFC 9562 UUID case variants address the same
manifest, including legacy uppercase names. Recovery re-reads the manifest only
after acquiring output locks, so a concurrent `recover` cannot act on a stale
prepared snapshot and delete outputs committed while it waited. Published
recovery requires both regular outputs to remain present before cleanup.
On interruption, `moon run cmd/main -- recover <run-id>` validates the
resolved manifest paths, restores replaced outputs, removes staging files, and
deletes the manifest. Manifest, output, backup, and staging paths must be
pairwise distinct under exact, case, and filesystem-normalization alias checks;
a manifest that aliases another transaction path is rejected before recovery
changes files. Older manifests without a `stage` field remain recoverable.
Recovery reads a
regular manifest through a shared lock with a validated-size bounded read,
rechecks path and handle identity plus size/mtime, rejects manifests over 1 MiB,
over 256 JSON nesting levels, or that change during reading, and ignores empty
`TEMP`/`TMP` (or `TMPDIR` on POSIX) values so a relative manifest is never
spilled into the working directory. If
the system temporary directory is lost before recovery, that recovery record
is unavailable. Direct `run_dataframe_adapter` callers still receive events for
their own publication and remain responsible for coordinating that second
write.

Adapter CLI processes that target the same canonical output directory
coordinate through ordered, sharded exclusive advisory lock files in the
system temporary directory. Using the realpath of the directory means case or
Unicode aliases of the same output cannot select different locks on
case-insensitive filesystems. Lock files are opened read-only because they
contain no payload and may be read-only after backup restoration. Locks are
held across transaction preparation, publication, and commit or rollback;
recovery takes the same locks before changing files.
Concurrent runs with different run IDs therefore complete in one serialized
order, and the final Parquet/event pair always belongs to the same run. The
zero-byte lock files are intentionally retained for safe reuse across
processes; there are at most 4,096 shard files in one temporary directory.
Output paths that collide with any coordination lock path used by the run are
rejected.

A new run scans the system temporary directory for valid incomplete
transaction manifests. If any unresolved manifest references either output
path, the new run fails and names the run that must be recovered first.
Corrupt manifests and manifests whose filename disagrees with their stored run
ID are ignored because the recovery command cannot address them. Manifests are
created with owner-only permissions. The directory scan streams entries
instead of sorting the complete listing, and coordination-lock or
transaction-manifest basenames are reserved from adapter outputs.

It also runs the adapter against a CSV missing `customer_id` and requires:

- exit code `2`;
- an actionable `customer_id` diagnostic;
- no lineage event file on failure.

`scripts/verify_moonframe_adapter_module.py` runs the nested module's eleven tests
against a verifier-built temporary workspace with current source and an
isolated published dependency on both the default target and native in
Windows/Linux CI, where a platform C compiler is available. The
event-ownership test verifies that
clearing one returned event's Schema cannot mutate the other event. The
destination-preflight test proves missing parents and directory destinations
fail before an absent input CSV is read. Another test proves direct library
calls reject non-regular or missing inputs before output creation. The
known leap-second tests place `:60` after `:59` and before the next minute, and
an illegal future second `60` is rejected before outputs are created. The
nullable-data test contains missing
`order_id` and `amount` keys plus a missing non-key `customer_id`; it verifies
that only key-null rows are dropped, the retained rows and values survive
Parquet write/reopen, and the remaining non-key null is preserved. A direct API
test replaces an existing read-only Parquet destination and checks that no
replacement staging files remain.
`scripts/verify_moonframe_adapter.py` also runs one full CSV-to-Parquet CLI
workflow on native, validates both emitted events against the official
OpenLineage schema, and proves a hardlink alias leaves the CSV bytes unchanged
while publishing a valid detached Parquet file. It verifies handled-failure
rollback, successful replacement of existing outputs, recovery of both partial
and existing-output transactions, and rejection of an invalid manifest whose
backup path escapes the output directory. It also checks manifest/output
collisions (including case-equivalent paths on case-insensitive filesystems),
cross-role backup collisions, a backup alias to the manifest itself, oversized
or changing manifest bounds, overlapping and misnamed stale transactions,
output paths colliding with coordination lock paths, read-only lock files on
POSIX, owner-only manifest permissions, UUID-case recovery, concurrent recovery
after a waiting run commits, published-phase recovery, missing published-output
rejection, live Windows backup-cleanup fault visibility, and empty temporary-directory
environment fallback/failure behavior. Deeply nested corrupt manifests are
ignored during overlap scans and fail explicitly on recovery before JSON-tree
allocation. A big-input/small-input concurrency
test proves the second same-output writer cannot complete before the first
releases its directory output locks and that the final serialized pair is internally
consistent.

The standalone adapter module declares `wasm` and `native` support because its
atomic filesystem publication uses MoonBit's async filesystem backend. The
root MoonLineage library remains tested on default, Wasm GC, JS, and native
targets.

`scripts/verify_moonframe_adapter_module.py` checks both resolutions in
temporary directories: a generated workspace member against current local
source and an isolated copy against published
`404-32/moonlineage@0.21.11`. Both run strict checks, 11 default-target tests,
and 11 native tests.

## Dependencies and licensing

MoonFrame is Apache-2.0 and is resolved from Mooncakes; no source is vendored.
See `examples/moonframe-adapter/THIRD_PARTY_NOTICES.md`.
