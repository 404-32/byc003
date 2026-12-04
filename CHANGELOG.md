# Changelog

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
