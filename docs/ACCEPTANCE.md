# Final acceptance matrix

This matrix maps the competition's final acceptance requirements to concrete,
reproducible evidence. A requirement is not considered satisfied because of a
README claim alone.

| Requirement | Current evidence |
| --- | --- |
| 1. MoonBit is the main language and `moonc >= 1.0.0-rc3` | The model, parser, graph, query engine, snapshots, SQL lineage, CLI routing, report generation, and tests are MoonBit. `python scripts/check_toolchain.py` rejects rc1, rc2, and older pre-releases and can enforce `MOONBIT_EXPECTED_VERSION` for exact local audits. |
| 2. Public GitHub repository with clear history | Public repository and focused commits: initial implementation, OpenLineage interoperability, correctness hardening, and release verification. |
| 3. Clear source structure and working core features | Root MoonBit code is split into model, graph storage/ingest/query, event identity, OpenLineage helper/URI/decode/encode, schema diff/policy, SQL lineage, chronology, snapshot, and JSON-limit modules; core tests are split into five domain files. `cmd/main` separates bounded I/O, presentation, HTML/SVG reporting, and routing; the MoonFrame transaction adapter separates coordination from recovery. `compat/` and `scripts/` hold fixtures and independent verification. |
| 4. Reproducible README | README documents the compiler minimum and CI pin, package installation, source layout, language responsibilities, CLI commands, event format, examples, flow diagram, complete end-to-end case, compatibility baseline, and known limitations. |
| 5. CI covers check, build, and test | GitHub Actions installs MoonBit's explicit stable `pre-release` channel on Windows and Unix, verifies the compiler minimum, installs Python, runs a release build, formatting, strict checks, unit tests, Wasm GC/JS/native core tests, extracts and tests the generated package archive, runs a native CLI demo, CLI/report scenarios, independent oracles, the MoonFrame adapter, and OpenLineage interoperability on Windows and Linux. |
| 6. Runnable example | `moon run cmd/main -- demo`, `examples/orders.ndjson`, `examples/column-lineage.sql`, the MoonFrame CSV-to-Parquet program, impact/upstream queries, event- and snapshot-backed self-contained HTML report generation with an 8 MiB output budget, and compatibility round trips run without private services or network at runtime. |
| 7. Complete tests for core paths | Both numerical thresholds remain exceeded. The root package has 137 core tests on default, Wasm GC, JS, and native targets, covering all event families, graph/snapshot/chronology/schema/SQL behavior, RFC 3339 rules, mixed-case UUID run identity and global job ownership, standard facet references, exact semantic deduplication, preserved-number grammar, lossless replay, OpenLineage extension preservation, hostile terminal/HTML/Bidi escaping, bounded reports, atomic/concurrent outputs, crash-atomic Windows read-only replacement, path aliases, resource limits, committed-phase recovery, and reserved-keyword-safe SQL lineage. Eleven adapter tests run in both current-source and isolated published-dependency projects on default and native targets, including UUID-case recovery, concurrent recovery, missing committed-output rejection, and publication/cleanup faults. `scripts/verify_scenario_ledger.py` derives 421 unique executable scenarios: CLI 77, input matrix 60, chronology 43, schema 20 plus scale 3, graph 36, generated column 20 plus lineage 28 plus scale 3, snapshot 13 plus budget 1 plus workflow 48, dedup/decimal/graph-run/package/report cases 1 each as inventoried, graph stress 5, graph-ingest scale 3, and adapter 55. Independent OpenLineage 2.0.2 schema, URI/RFC 3339 format, Python consumer, and benchmark evidence supplement the core suite. |
| 8. Published on Mooncakes | The Mooncakes edition is `404-32/moonlineage@0.21.12`; the release gate verified a clean temporary consumer under rc3, committed-Git-blob source-hash comparison for all 40 packaged root, CLI, and MoonFrame adapter source/interface/manifest files, 6 public API tests on both default and native targets, and all eighteen installed CLI workflows, including event- and snapshot-backed offline HTML reporting, explicit quoted namespace/name labels in plain CLI and HTML, byte equality with the packaged report example, graph/CSP checks, and snapshot/event report equivalence beyond the source basename. Exact registry identity and consumer evidence are recorded in [the release audit log](audits.md); post-publication machine-readable evidence is committed alongside the release tag. |
| 9. OSI-approved license and source compliance | Apache-2.0 license. OpenLineage specification fixtures are pinned and attributed in `compat/spec/THIRD_PARTY_NOTICES.md`; no reference implementation source is copied. |

## Mandatory release gate

```bash
python scripts/check_toolchain.py
moon build --release --deny-warn
moon fmt --check
moon check --deny-warn
moon test
moon test -p 404-32/moonlineage --target wasm-gc
moon test -p 404-32/moonlineage --target js
moon test --target native
moon run --target native cmd/main -- demo
moon run cmd/main -- demo
moon run cmd/main -- validate examples/orders.ndjson
moon run cmd/main -- status examples/orders.ndjson orders clean
moon run cmd/main -- validate-json examples/orders.ndjson
moon run cmd/main -- impact examples/orders.ndjson s3 raw/orders
moon run cmd/main -- impact-json examples/orders.ndjson s3 raw/orders
moon run cmd/main -- upstream examples/orders.ndjson ml fraud-model-v3
moon run cmd/main -- upstream-json examples/orders.ndjson ml fraud-model-v3
moon run cmd/main -- status-json examples/orders.ndjson orders clean
moon run cmd/main -- snapshot examples/orders.ndjson _build/orders.snapshot.json
moon run cmd/main -- --snapshot _build/orders.snapshot.json impact s3 raw/orders
moon run cmd/main -- snapshot-update _build/orders.snapshot.json examples/orders.ndjson _build/orders.updated.snapshot.json
moon run cmd/main -- schema-check compat/schema-before.json compat/schema-compatible-after.json
moon run cmd/main -- column-lineage examples/column-lineage.sql
python scripts/verify_cli.py
python scripts/verify_input_matrix.py
python scripts/verify_snapshot_matrix.py
python scripts/verify_snapshot_budget.py
python scripts/verify_snapshot_workflow.py
python scripts/verify_scenario_ledger.py
python scripts/verify_graph_oracle.py
python scripts/verify_chronology_oracle.py
python scripts/verify_schema_oracle.py
python scripts/verify_schema_scale.py
python scripts/verify_dedup_scale.py
python scripts/verify_decimal_scale.py
python scripts/verify_graph_stress.py
python scripts/verify_graph_ingest_scale.py
python scripts/verify_graph_run_scale.py
python scripts/verify_column_oracle.py
python scripts/verify_column_scale.py
python scripts/verify_column_lineage.py
python scripts/verify_moonframe_adapter_module.py
python scripts/verify_moonframe_adapter.py
python scripts/benchmark_graph.py --sizes 100,500,1000 --repeat 3
python scripts/verify_release_consumer.py
python scripts/verify_openlineage.py \
  compat/run-event.json \
  _build/compat/run-event.roundtrip.json
python scripts/verify_openlineage_variants.py compat _build/compat
```

CI must pass on Windows and Linux. A Mooncakes release is complete only after
the exact version is installed in a fresh consumer project and its documented
commands succeed.

## Honest boundaries

- Runtime graph state is in memory; snapshots persist and replay accepted source
  events, but there is no incremental database store.
- CLI round-trip and snapshot files use synced temporary files plus same-directory
  atomic replacement; failed writes leave no partial destination. Inputs are
  read through one shared-locked handle with size/mtime rechecks, which detects
  changes during read and coordinates cooperating MoonBit processes; writers
  that do not participate in advisory locking remain outside the guarantee.
- CLI and adapter inputs must be regular files. Event/schema files above
  64 MiB are rejected before reading; snapshots allow 67,174,400 bytes to cover
  the envelope/separator margin around a valid near-limit event stream.
  Accepted input still fits in memory and should be split by the producer for
  larger histories.
- Single events/lines above 1 MiB of UTF-8 data and NDJSON files above 10,000
  events are rejected before parsing the offending item. CLI snapshot replay
  also enforces the 10,000-event bound.
- Text and programmatic JSON decoder inputs are rejected above 256 nested
  object/array levels for events and schemas. Snapshots allow 258 levels so the
  root object and `events` array do not reject a valid 256-level event.
- Column-lineage SQL files are limited to 1 MiB before CLI reading, and the
  library parser rechecks the UTF-8 byte bound before tokenization.
- Custom facet payloads are preserved but not semantically validated against
  every registered custom schema.
- Programmatic `Json` values already parsed without `preserve_number_repr=true`
  cannot recover exact decimal text lost by their caller; text and CLI paths
  preserve it.
- Terminal-facing CLI diagnostics, human labels, and JSON string values escape
  C0/C1 controls, Unicode line separators, and all standard `Bidi_Control`
  characters; JSON escapes preserve parsed data values.
- Producer and facet metadata accept RFC 3986 ASCII URIs; non-ASCII IRIs and
  arbitrary colon-containing strings are rejected.
- The MoonFrame adapter CLI coordinates Parquet and event outputs through a
  system-temporary transaction manifest that stages and syncs both new files
  before syncing backup copies and atomically replacing old outputs, with
  handled-failure rollback and `recover <run-id>`. Manifest, output, backup,
  and staging paths must be pairwise distinct under exact and filesystem alias
  checks; manifest reads are bounded to 1 MiB. If the system temporary directory is lost, the
  recovery record is unavailable. Direct `run_dataframe_adapter` callers still
  publish Parquet only and receive events for their own second write;
  `run_dataframe_adapter_staged` exposes the staged physical-path contract.
- A published transaction is atomically marked with `phase: "published"` before
  backup cleanup. Cleanup failures are surfaced, retain that recovery record,
  and `recover <run-id>` completes cleanup without restoring old outputs.
  UUID recovery is case-insensitive for RFC 9562 identifiers, and recovery
  re-reads the manifest after acquiring output locks so it cannot act on a
  superseded prepared snapshot. A published manifest requires both regular
  outputs to exist before cleanup. In the coordinated adapter CLI transaction,
  Windows read-only replacement temporarily moves the old output into its
  tracked backup, so that path has a brief missing-path window. Generic CLI and
  direct Parquet writers instead clear the read-only bit and retry the direct
  atomic rename, with no move-aside crash window.
- The CLI file workflow uses the MoonBit async filesystem backend; the pure
  library is separately tested on wasm-gc, JavaScript, and native. Native
  builds require MSVC on Windows or GCC/Clang on Unix-like systems.
- Windows native builds of deeply nested `.mooncakes` examples require short
  checkout/temporary paths because the MoonBit compiler can hit the legacy OS
  path-length limit on long paths.
- Historic tags `v0.21.1`-`v0.21.6` lack documents that were re-added after an
  earlier history-cleanup rewrite, and registry-only `0.21.8` was superseded by
  `0.21.9` without being promoted to a tagged Release. This is recorded rather
  than hidden; releases from `0.21.9` onward have complete tag trees.

These boundaries are also listed in the README, compatibility document, and
development roadmap.
