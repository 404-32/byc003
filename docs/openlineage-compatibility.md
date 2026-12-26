# OpenLineage compatibility

## Compatibility baseline

MoonLineage pins its interoperability contract to:

| Component | Version |
| --- | --- |
| OpenLineage core JSON Schema | `2.0.2` |
| SchemaDatasetFacet | `1.2.0` |
| Verification consumer | `openlineage-python 1.55.0` |

The compatibility fixtures are copied from OpenLineage commit
`eb2313393cde2fd798ea6dd589e3fc7d9103fd18` and retained under
`compat/spec/`.

## Supported behavior

MoonLineage currently supports the three OpenLineage core event families:

- `START`, `RUNNING`, `COMPLETE`, `ABORT`, `FAIL`, and `OTHER` event types.
- DatasetEvent static dataset metadata and facets.
- JobEvent static job metadata, inputs, outputs, and facets.
- Required `eventTime`, `producer`, `schemaURL`, `run.runId`, `job.namespace`,
  and `job.name` fields.
- RFC 3339 event timestamps and canonical UUID run identifiers.
- RFC 3986 ASCII URI syntax for `producer`, `_producer`, and `_schemaURL`
  values, including component-specific character classes, userinfo/host/port
  structure, bracketed IPv6/IPvFuture literals, a single fragment delimiter,
  well-formed percent escapes, and scheme validation.
- Run facets and Job facets.
- Dataset facets, input facets, and output facets.
- Required BaseFacet `_producer` and `_schemaURL` metadata.
- SchemaDatasetFacet `1.2.0`, including optional field descriptions, ordinal
  positions with exact decimal-integer validation, nested fields, and the
  MoonLineage nullability extension.
- Boolean `_deleted` metadata on Job/Dataset facets; deleted schema facets stay
  lossless in events but are not projected as active schema fields. Clearing a
  decoded active schema replaces preserved raw fields with `fields: []`, while
  adding fields to a deleted facet clears `_deleted` during encoding.
- Unknown facet payloads and extension properties are retained.
- Numeric literal spellings in parsed event and snapshot text are retained, so
  lossless round trips do not expand scientific notation or decimal padding.
- Missing optional arrays and present-but-empty facet containers are
  distinguished and preserved. Adding datasets to a decoded sparse RunEvent
  or JobEvent causes the corresponding array to be emitted and retained in
  snapshots instead of being hidden by the earlier absence flag.
- Programmatic events admitted to a graph are encoded and passed through the
  same RunEvent, JobEvent, or DatasetEvent decoder used for text input.
  Invalid metadata, non-finite programmatic numbers, over-depth facets or
  schema trees, duplicate fields, and other non-replayable values are not
  stored in graph state.
- Repeated RUNNING and OTHER events are retained when their content differs.
- Idempotency buckets use an order-independent structural JSON fingerprint and
  canonical exact-decimal number keys followed by exact recursive equality, so
  JSON key order and equivalent numeric spellings do not change duplicate
  classification while adjacent large integers remain distinct. RunEvent
  fingerprints and equality canonicalize the RFC 9562 UUID letter case, so
  case-only duplicates count once without altering the stored source event.
  Within a graph, one canonical Run UUID has one job owner; reusing that UUID
  for another job is rejected because the schema identifies it as globally
  unique, and CLI validation/snapshot paths report the conflicting event index.
  The canonical UUID view also applies to standard `ParentRunFacet`,
  `JobDependenciesRunFacet`, and `LineageFacet` references in Run, Job, and
  Dataset events, identified by their official facet `_schemaURL`; opaque
  custom-facet `runId` strings remain case-sensitive.
- Event chronology uses UTC-normalized time and ingestion order only to break
  equal-instant ties; stale events cannot regress a run's current state.
- Accepted RFC 3339 leap seconds (`:60`) sort between `:59` and the following
  minute. `:60` is accepted only when UTC normalization lands on `23:59:60` of
  a known positive IERS leap-second date listed in
  [event semantics](event-semantics.md); ordinary minutes and unknown/future
  dates are rejected. Year `0000` and known leap seconds remain available in
  standard mode but are rejected by `validate/validate-json --consumer-compatible` and
  `validate_openlineage_python_time`, because `openlineage-python 1.55.0`'s
  Python `datetime` parser cannot represent them.
- The official top-level `oneOf` permits a RunEvent to carry an extension named
  `dataset` and a DatasetEvent to carry an extension named `run`; MoonLineage
  preserves both through decode, graph ingestion, CLI round-trip, and snapshots.
  JobEvent with a `dataset` field, DatasetEvent with a `job` field, and
  JobEvent/DatasetEvent ambiguity remain rejected explicitly.

For normalized events created by MoonLineage, generated SchemaDatasetFacets
automatically receive `_producer`, `_schemaURL`, and field metadata.

## Out of scope

- Semantic validation of every registered custom facet schema.
- Scheduler-specific lifecycle rules beyond RunEvent field validation.
- Non-JSON transports. MoonLineage operates on JSON values and NDJSON files.
- Text JSON nesting beyond 256 object/array levels for events and schemas is
  rejected before the recursive parser runs; snapshots allow 258 levels for
  their root object and `events` array. Programmatic decoder inputs are checked
  by the same iterative depth bound.

These boundaries are part of the compatibility contract rather than implicit
behavior.

## Verification flow

```text
canonical RunEvent
       |
       v
MoonLineage decode -> normalized model -> encode
       |
       +--> official JSON Schema 2.0.2: valid
       +--> openlineage-python 1.55.0: reconstructable
       +--> canonical input == round-trip output
```

The fixture `compat/run-event.json` contains Run facets, Job facets, output
Schema facets with nested metadata, input facets, output facets, custom dataset
properties, and a custom top-level extension.

CI executes `scripts/verify_openlineage.py` after the MoonLineage round trip.
The verifier fails on schema errors, consumer reconstruction errors, missing
facet metadata, or any semantic JSON difference. It also registers independent
URI and RFC 3339 checks and includes negative controls, so missing optional
`jsonschema` format plugins cannot silently turn validation into a no-op.
