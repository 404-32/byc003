# Release verification

## Purpose

Mooncakes publication is complete only when the registry artifact can be
installed by a project that does not share the source checkout's dependencies or
cached package state.

From `0.21.12` onward, release verification requires
`scripts/check_toolchain.py` to accept `moonc >= 1.0.0-rc3`.

`scripts/verify_package_archive.py` first builds the local archive with
`moon package --list`, extracts it into a fresh directory, checks every packaged
source bytes and CLI/example document, then runs strict checking, all 137 tests,
default+native event report generation, snapshot creation, default+native
snapshot-backed reporting, and six default/native public API tests from a
separate local workspace consumer.

`scripts/verify_release_consumer.py` performs this check:

1. Requires a clean Git worktree.
2. Reads the exact version from `moon.mod`.
3. Creates a temporary consumer project.
4. Runs `moon add 404-32/moonlineage@<version>`.
5. Confirms the installed package reports the requested version.
6. Compares SHA-256 hashes for every packaged MoonBit file, generated interface,
   package manifest, and nested adapter source against the committed `HEAD` Git
   blob, avoiding false mismatches from Windows CRLF working-tree checkout
   normalization.
7. Runs strict checking and six public API tests in the consumer, covering
   graph queries, static-event idempotency, static-job status, defensive
   source-event snapshots, parsed-JSON schema decoding, exact decimal integer
   validation, mixed-family decoder rejection, graph view immutability,
   global Run UUID ownership, and Python-consumer timestamp compatibility. The
   same six public API tests are also executed on the native target.
8. Executes the installed CLI from the exact downloaded package archive through
   `demo`, `validate`, `validate-json`, `impact`, `impact-json`, offline HTML
   `report`, `upstream`, `upstream-json`, `status`, `status-json`, `roundtrip`,
   `snapshot`, `replay`, snapshot-backed `impact`, snapshot-backed `report`,
   `snapshot-update`, `schema-check`, and `column-lineage` (eighteen installed
   CLI workflows), plus rejection of an unknown dataset target. Installed event
   reports must byte-match the packaged example, retain graph/CSP markers, and
   snapshot reports must match after normalizing only the source basename.
9. Emits a machine-readable JSON evidence report with all CLI command results
   and the exact source hashes.

```bash
python scripts/verify_release_consumer.py \
  --output _build/release-consumer.json
```

The script accepts `--moon` for an explicit compiler path and `--source-root`
for release automation that checks a previously built checkout.

## Failure behavior

The command exits nonzero when:

- the source worktree is dirty;
- Mooncakes resolves a different version;
- a critical file is missing;
- source and published hashes differ;
- consumer checking or tests fail;
- native public API tests fail or a platform C compiler is unavailable;
- an installed CLI command fails or returns unexpected output;

No timing threshold is involved. Network access to Mooncakes is required.

## Historical provenance notes

- `v0.21.1` through `v0.21.6` were rewritten during an earlier history-cleanup
  request. Their trees retain release evidence JSON but not the project
  documents that were re-added from `v0.21.7` onward.
- Mooncakes `0.21.8` was published as an intermediate candidate and superseded
  by `0.21.9` after post-publication cleanup verification found the issue
  documented in the changelog. It is intentionally not promoted with a tag or
  GitHub Release.
- `v0.21.7`, `v0.21.9`, and all subsequent promoted releases have complete
  documentation, tag, Release, Mooncakes, CI, and exact-consumer evidence.
