# Architecture

MoonLineage separates interoperability, lineage modeling, graph queries, and
command-line presentation.

```text
OpenLineage JSON
      |
      v
normalized events and schema facets
      |
      v
idempotent incremental graph
      |
      +--> upstream / downstream traversal
      +--> affected jobs
      +--> schema changes
      +--> compatibility policy
      |
      v
CLI validation and impact reports
HTML/SVG reports, snapshots, and portable artifacts
```

## Layers

### Event layer

`LineageEvent`, `DatasetRef`, and `SchemaField` form the normalized model.
Raw Run, Job, Dataset, input, and output facet containers are retained alongside
the typed Schema projection. `decode_run_event_text` validates required
OpenLineage `2.0.2` fields, RFC 3339 timestamps, UUID run IDs, and RFC 3986
ASCII URIs in producer and facet metadata, producing actionable JSON-path
errors. Schema facet shorthand inputs validate supplied `_producer`,
`_schemaURL`, and `_deleted` metadata with the same policy as complete dataset
objects while retaining compatibility with metadata-free shorthands.
`encode_run_event` preserves extension properties, empty containers, and nested
Schema metadata during round-trip output.

### Graph layer

`LineageGraph` stores normalized events, materialized jobs, and dataset IDs.
Applying an event is idempotent only when the complete event is a duplicate;
this applies to RunEvent, DatasetEvent, and JobEvent duplicates. Distinct
RUNNING and OTHER payloads from the same run remain available. Event candidate
buckets include an order-independent structural JSON fingerprint and linear
canonical exact-decimal number keys, followed by exact recursive equality, so
wide same-timestamp/same-run payloads do not trigger quadratic comparison
scans and large integers beyond Double precision are not collapsed.
Job/run/dataset
indexes, private per-job input/output membership sets, per-job run membership
sets, and sorted adjacency lists with an increasing-index append path and
binary insertion avoid repeated full-graph or per-dataset membership scans;
length-prefixed identity keys preserve
arbitrary namespace and name contents without delimiter collisions.
`contains_dataset` resolves target existence directly through the dataset index,
and `job_status` examines only the requested job's indexed runs.
Run UUIDs are indexed canonically and globally: one canonical UUID owns one job
within a graph, and reuse by another job is rejected before any graph mutation.
The checked event-application API reports conflicts, while the compatibility
`apply` method returns `false`.
All graph internal fields are private. `apply`, `apply_job_event`, and
`apply_dataset_event` deep-copy event containers, `source_events` returns
deep-copied views, and event/dataset constructors recursively detach schema and
facet containers so callers cannot mutate internal snapshot history. Graph queries are
breadth-first and use map-backed visited sets, so cycles terminate without
quadratic membership scans. Output order follows job insertion order, including
edges added by later events for an existing job. Downstream jobs are matched by
their inputs and upstream jobs by their outputs; the opposite edge direction is
never used because it creates false positives for sibling branches and
unrelated producers of the same dataset.

### Change analysis

`diff_schema` compares bounded field snapshots and reports additions, removals,
type changes, and nullability changes. Duplicate detection, parsed-field
metadata lookup, and compatibility diffs use hash indexes so wide schemas stay
linear instead of rescanning every field. `schema_compatibility_report` adds a
stable severity policy and machine-readable JSON representation without parsing
presentation strings or inferring SQL semantics.

### Column lineage

The bounded SQL parser tokenizes only documented identifiers and punctuation,
then compiles direct projections into source-column references. It resolves
table aliases, supports multiple equality-based `INNER JOIN`s whose `ON`
clauses may combine equalities with `AND`, and combines matching `UNION ALL`
outputs. Any construct outside that grammar becomes an error; the parser never
emits a partial lineage map. SQL text above 1 MiB is rejected before
tokenization so malformed input cannot amplify into an unbounded token stream.
Alias, output, source-table, and union-source validation uses hash indexes so
near-limit valid queries remain linear instead of rescanning prior projections
or joined sources. Keywords and identifier comparisons are ASCII
case-insensitive, while source-table, output, and input-column spellings
preserve the first written form in reports.
The 141-entry standard/common deny-list applies to tables, aliases, qualified
columns, and the first unqualified projection position; it is documented as a
conservative cross-dialect guard rather than an exhaustive SQL standard claim.

### CLI layer

The CLI accepts newline-delimited OpenLineage events and exposes validation,
round-trip, impact, upstream, status, snapshot, `snapshot-update`, replay,
schema-check, `report`, and column-lineage workflows, including JSON validation,
impact, upstream, and job-status reports. `report` renders a bounded,
self-contained HTML/SVG impact view with escaped names, upstream and downstream
job lists, explicit quoted `namespace="..." · name="..."` labels, visible control/Bidi
escapes, an 8 MiB pre-render byte estimate and post-render exact check, and
atomic replacement. Query and report commands
accept `--snapshot` to read a persisted snapshot directly. `validate-json` emits
a machine-readable summary that keeps
accepted input event lines separate from de-duplicated RunEvents and emits no
partial JSON on failure.
It has no dashboard or database dependency, making it useful in CI and local
development. Event/schema input files are bounded to 64 MiB, snapshot text to
67,174,400 bytes, event lines to 1 MiB of UTF-8 data, both NDJSON input and
snapshot replay to 10,000 events, and text JSON nesting to 256 levels for
events/schemas (258 for the snapshot envelope) before parsing; programmatic
`Json` decoder inputs are checked with the same limits using an explicit stack.
Input paths are checked for regular-file kind before open to avoid blocking on
FIFOs/devices, then opened once, shared-locked, decoded through the opened
handle by reading exactly the validated byte count, and rechecked for
path and handle size/mtime changes. NDJSON records are scanned by reusing
string views between newline code units rather than materializing a split
array for every physical line. Snapshots and event text are serialized as
compact JSON through an iterative MoonBit task stack with preserved number
literals; scalar values still use the standard serializer so numeric spellings
and escaping remain byte-identical to `.stringify()`. Human-readable
dataset and job labels, error diagnostics, and JSON string values
escape ASCII/C1 controls, Unicode line separators, and all standard
`Bidi_Control` characters so untrusted names cannot inject terminal escapes or
forge report lines. JSON values use `\uXXXX` escapes inside strings and remain
semantically identical for consumers. CLI and adapter output staging files are
created exclusively before writing, then atomically renamed after the event
stream is synced or the staged Parquet file is reopened and validated. Text
staging writes through the exclusively created file handle before syncing,
closing, and renaming. On Windows a replace-blocked regular destination clears
the read-only attribute and retries the same direct atomic rename; it never
moves the old output into an unmanifested random backup, so forced termination
leaves either complete destination file rather than a missing path. The
coordinated adapter CLI transaction still uses its manifest-tracked move-aside
fallback when the direct replace is read-only blocked.
Staging paths use short fixed-prefix names in the destination directory instead
of appending long suffixes to near-limit output basenames. When a Windows
destination parent is near `MAX_PATH`, root CLI and adapter staging switch to
exclusive 1-4 character base36 candidates with bounded retries and never reuse
the output basename. Adapter CLI publication across Parquet and events is
coordinated by a validated system-temporary transaction manifest. Both outputs
are staged and synced before existing files are copied to synced backups and
atomically replaced, so old outputs remain visible during generation; handled
failures roll back and interruption recovery removes staged files. Legacy
manifests without a stage field remain recoverable. Manifest reads are
regular-file checked, shared-locked, and bounded to 1 MiB; manifest, output,
backup, and staging paths must be pairwise distinct under OS alias rules before
any file is changed.
Full `snapshot` regeneration and in-place `snapshot-update` commands targeting
the same canonical output directory acquire the same read-only-opened
exclusive sharded output lock in the system temporary directory before loading
their inputs. Hashing the directory realpath avoids case and Unicode alias
split-lock races on case-insensitive filesystems. The
adapter library reads CSV bytes from its locked handle and parses the decoded
text in memory, so it does not reopen the input path. Adapter CLI writers that
share an output directory acquire ordered, sharded exclusive advisory locks in
the system temporary directory and hold them through publication or recovery,
so overlapping different-run publications cannot mix Parquet and event pairs.
Valid incomplete transaction manifests with overlapping outputs block new runs
until recovered; the temporary directory is streamed rather than sorted into
one in-memory listing. After both outputs publish, the manifest is atomically
rewritten with `phase: "published"` before backup cleanup. Cleanup failures are
reported and retain the published manifest so `recover` only completes cleanup;
prepared-phase recovery still rolls back. Manifest lookup canonicalizes RFC 9562
UUID case and also finds legacy uppercase names. Recovery re-reads the manifest
only after acquiring output locks and refuses to touch files if the transaction
completed or changed while waiting; published recovery also requires both
outputs to exist as regular files before removing backups/manifest.
Coordination-lock and transaction-manifest basenames are reserved from CLI
outputs. Programmatic events are depth-checked, checked for finite bare numbers
or RFC 8259-valid preserved number representations, and normalized through the official decoders before
graph state stores them. Core
tests and CLI demos run on native in addition to
Wasm and JS targets when a platform C compiler is available.

### MoonBit source modules

- `model.mbt` owns public event, dataset, job, schema, status, and change types.
- `graph_storage.mbt`, `graph_ingest.mbt`, `graph_queries.mbt`, and
  `event_identity.mbt` separate private graph state, admission, queries, and
  exact event identity.
- `openlineage_json_helpers.mbt`, `uri_validation.mbt`,
  `openlineage_decode.mbt`, `openlineage_encode.mbt`, and
  `openlineage_variants.mbt` separate JSON ownership, RFC 3986 checks, decode,
  normalization, and iterative serialization.
- `schema_diff.mbt`, `schema_policy.mbt`, `column_lineage.mbt`, `event_time.mbt`,
  `snapshot.mbt`, and `json_limits.mbt` hold bounded independent domains.
- `cmd/main/io.mbt`, `presentation.mbt`, `report.mbt`, and `main.mbt` separate
  bounded file I/O, report formatting, HTML/SVG presentation, and routing.
- Adapter transaction coordination and recovery live in separate files while
  sharing one manifest contract.
- Five `*_test.mbt` files group core blackbox tests by codec/graph, column/schema,
  state/codec, ownership/security, and deep/resource limits.

## Design boundaries

- No scheduler or execution engine.
- No direct database or object-store I/O.
- No hidden global state.
- Only the six RunEvent states defined by the OpenLineage schema are accepted.
- Unknown Facet payloads are preserved, but only SchemaDatasetFacet fields are
  projected into typed query structures.
- Schema compatibility covers additions, removals, type changes, and explicit
  nullability changes; it does not infer source-language or SQL semantics.

## Planned extensions

- Broader custom-facet conformance suites.
- SARIF presentation for CI platforms.
- Incremental snapshot storage and compression.
- Additional explicitly bounded SQL lineage constructs.
