# Final acceptance matrix

This matrix maps the competition's final acceptance requirements to concrete,
reproducible evidence. A requirement is not considered satisfied because of a
README claim alone.

| Requirement | Current evidence |
| --- | --- |
| 1. MoonBit is the main language and `moonc >= 1.0.0-rc1` | The library, parser, graph, CLI routing, and tests are MoonBit. `python scripts/check_toolchain.py` rejects older compilers and CI runs it. |
| 2. Public GitHub repository with clear history | Public repository and focused commits: initial implementation, OpenLineage interoperability, correctness hardening, and nightly quality policy. |
| 3. Clear source structure and working core features | Root package contains the model/graph and OpenLineage codec; `cmd/main` is the file CLI; `compat/` and `scripts/` contain conformance fixtures and external verification. |
| 4. Reproducible README | README documents the compiler minimum, package installation, source build, CLI commands, event format, examples, compatibility baseline, and known limitations. |
| 5. CI covers check, build, and test | GitHub Actions installs MoonBit and Python, checks the compiler minimum, runs a release build, formatting, strict checks, unit tests, Wasm GC/JS/native core tests, a native CLI demo, CLI scenarios, independent oracles, the MoonFrame adapter, and OpenLineage interoperability on Windows and Linux. |
| 6. Runnable example | `moon run cmd/main -- demo`, `examples/orders.ndjson`, `examples/column-lineage.sql`, the MoonFrame CSV-to-Parquet program, impact/upstream queries, and compatibility round trips run without private services. |
| 7. Complete tests for core paths | Both numerical thresholds remain exceeded. The root package has 107 core tests covering all three event families, static-event idempotency, defensive constructors, parsed-JSON decoders, and snapshots, invalid URIs and inputs, JSON nesting-depth rejection at exact event and snapshot-envelope boundaries, schema facet metadata and shorthand validation, deleted facets, recursive nested schema compatibility, parsed-JSON schema decoding, numeric-literal-preserving compact snapshots, round trips, UTC chronology, fractional timestamps, year-0000 calendar conversion, out-of-order lifecycle events, multi-run and static-job status, indexed identity keys, late-edge adjacency ordering, snapshot replay/corruption, event-family dispatch, self-loops, deterministic deduplication, directional graph traversal, false-positive impact cases, cycles, compatibility policy, every documented bounded-SQL rejection class, raw-line event byte limits including whitespace padding, exact and multibyte-enforced 1 MiB SQL input limit, wide-schema scale and duplicate guards, adapter destination alias/preflight guards, and column lineage; 3 additional adapter tests run in the pinned MoonFrame module on both the default and native targets, plus a native CSV-to-Parquet CLI smoke workflow. `scripts/verify_scenario_ledger.py` derives 253 unique executable scenarios: CLI 40, input matrix 52, chronology oracle 41, schema oracle 20, schema scale 3, graph oracle 36, generated column oracle 12, column lineage 13 (including two resource cases), snapshot matrix 13, graph stress 5 (up to 10,000 jobs), and adapter 18. The OpenLineage fixture path adds official-schema, independent URI/RFC 3339 format guards, and Python-consumer evidence. A reproducible release-profile benchmark records hardware and measured input sizes without asserting hardware-dependent pass thresholds. |
| 8. Published on Mooncakes | The Mooncakes edition is `404-32/moonlineage@0.18.8`; exact publication is verified with a clean temporary consumer, source-hash comparison covering all root, CLI, and MoonFrame adapter sources, 3 public API tests on both the default and native targets, and all fourteen documented CLI workflows executed from the freshly installed archive. |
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
moon run cmd/main -- schema-check compat/schema-before.json compat/schema-compatible-after.json
moon run cmd/main -- column-lineage examples/column-lineage.sql
python scripts/verify_cli.py
python scripts/verify_input_matrix.py
python scripts/verify_snapshot_matrix.py
python scripts/verify_scenario_ledger.py
python scripts/verify_graph_oracle.py
python scripts/verify_chronology_oracle.py
python scripts/verify_schema_oracle.py
python scripts/verify_schema_scale.py
python scripts/verify_graph_stress.py
python scripts/verify_column_oracle.py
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
  atomic replacement; failed writes leave no partial destination.
- CLI and adapter inputs must be regular files. Event/schema files above
  64 MiB are rejected before reading; snapshots allow 67,174,400 bytes to cover
  the envelope/separator margin around a valid near-limit event stream.
  Accepted input still fits in memory and should be split by the producer for
  larger histories.
- Single events/lines above 1 MiB of UTF-8 data and NDJSON files above 10,000
  events are rejected before parsing the offending item. CLI snapshot replay
  also enforces the 10,000-event bound.
- Text JSON inputs are rejected before parsing above 256 nested object/array
  levels for events and schemas. Snapshot text allows 258 levels so the root
  object and `events` array do not reject a valid 256-level event.
- Column-lineage SQL text is limited to 1 MiB before tokenization.
- Custom facet payloads are preserved but not semantically validated against
  every registered custom schema.
- Producer and facet metadata accept RFC 3986 ASCII URIs; non-ASCII IRIs and
  arbitrary colon-containing strings are rejected.
- MoonFrame's Parquet destination is written directly. Lineage event files are
  atomically replaced, but Parquet and events are not one atomic transaction.
- The CLI file workflow uses the MoonBit async filesystem backend; the pure
  library is separately tested on wasm-gc, JavaScript, and native. Native
  builds require MSVC on Windows or GCC/Clang on Unix-like systems.

These boundaries are also listed in the README, compatibility document, and
development roadmap.
