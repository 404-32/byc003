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
| 5. CI covers check, build, and test | GitHub Actions installs MoonBit and Python, checks the compiler minimum, runs a release build, formatting, strict checks, unit tests, portable-target tests, CLI scenarios, independent graph-oracle checks, the MoonFrame adapter, and OpenLineage interoperability. |
| 6. Runnable example | `moon run cmd/main -- demo`, `examples/orders.ndjson`, `examples/column-lineage.sql`, the MoonFrame CSV-to-Parquet program, impact/upstream queries, and compatibility round trips run without private services. |
| 7. Complete tests for core paths | The 80-test maturity threshold is achieved. The 80 core tests cover all three event families, invalid input, schema facets, recursive nested schema compatibility, round trips, chronology, multi-run status, snapshot replay/corruption, event-family dispatch, self-loops, deterministic deduplication, directional graph traversal, false-positive impact cases, cycles, compatibility policy, every documented bounded-SQL rejection class, and column lineage; 2 additional adapter tests run in the pinned MoonFrame module. Python verifiers add a 34-case independent malformed-input matrix plus one valid baseline, 2 resource-limit cases, 36 randomized DAG/cyclic oracle scenarios in CI (180 in extended validation), 4 supported and 7 rejected column-lineage cases, concurrent snapshot writes, adapter CSV/Parquet/OpenLineage/failure checks, and official-consumer checks. A reproducible benchmark records hardware and measured input sizes without asserting hardware-dependent pass thresholds. |
| 8. Published on Mooncakes | The Mooncakes edition is `404-32/moonlineage@0.14.0`; exact publication is verified with a clean temporary consumer and source-hash comparison covering all root, CLI, and MoonFrame adapter sources. |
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
moon run cmd/main -- demo
moon run cmd/main -- validate examples/orders.ndjson
moon run cmd/main -- impact examples/orders.ndjson s3 raw/orders
moon run cmd/main -- upstream examples/orders.ndjson ml fraud-model-v3
moon run cmd/main -- schema-check compat/schema-before.json compat/schema-compatible-after.json
moon run cmd/main -- column-lineage examples/column-lineage.sql
python scripts/verify_cli.py
python scripts/verify_input_matrix.py
python scripts/verify_graph_oracle.py
python scripts/verify_column_lineage.py
python scripts/verify_moonframe_adapter_module.py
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
- CLI inputs above 64 MiB are rejected before reading; accepted input still fits
  in memory and should be split by the producer for larger histories.
- Single events/lines above 1 MiB and NDJSON files above 10,000 events are
  rejected before parsing the offending item.
- Custom facet payloads are preserved but not semantically validated against
  every registered custom schema.
- The CLI file workflow uses the MoonBit async filesystem backend; the pure
  library is separately tested on wasm-gc and JavaScript.

These boundaries are also listed in the README, compatibility document, and
development roadmap.
