# Schema compatibility policy

## Purpose

`schema-check` compares two OpenLineage dataset schema snapshots and produces a
machine-readable report suitable for data-pipeline CI. It answers a narrow,
repeatable question: did the observed field contract change in a way that can
invalidate downstream consumers?

The policy does not parse SQL, infer source-language types, inspect row data, or
guess whether a consuming application tolerates a field removal.

## Inputs

Each input may be:

- a complete OpenLineage dataset object with `facets.schema.fields`;
- an object containing `facets.schema`;
- a bare schema facet object containing `fields`;
- a bare fields array.

When a bare facet or nested `facets.schema` shorthand supplies `_producer`,
`_schemaURL`, or `_deleted`, those metadata values are validated with the same
rules as a complete OpenLineage dataset. A deleted schema facet, non-boolean
`_deleted`, malformed URI, or unsupported SchemaDatasetFacet URL is rejected.
The metadata-free shorthand remains supported.

For a complete dataset, the schema facet must exist. Missing schema metadata is
reported as an error; it is never interpreted as an empty schema.
When both inputs are complete datasets, their `namespace` and `name` must match;
schemas for unrelated datasets are rejected rather than compared.

The included reproducible example is:

```bash
moon run cmd/main -- schema-check \
  compat/schema-before.json \
  compat/schema-compatible-after.json
```

Library callers that already parsed JSON can pass the value to
`decode_schema_json`; `decode_schema_text` is its text-parsing wrapper and the
CLI uses the parsed form to avoid duplicate parsing.

## Classification

| Change | Severity | Compatible |
| --- | --- | --- |
| Field added | `compatible` | Yes |
| Field removed | `breaking` | No |
| Field type changed | `breaking` | No |
| Nullable changed from `false` to `true` | `warning` | Yes |
| Nullable changed from `true` to `false` | `breaking` | No |

Nullability is compared only when both snapshots explicitly provide it. The
policy does not invent a default when OpenLineage omits the optional value.
Nested struct fields are compared recursively and reported with dotted paths
such as `address.geo.lng`. Literal `.` and `\` characters inside a field name
are escaped with a backslash, so a top-level field named `a.b` is reported as
`a\.b` and cannot be confused with nested field `a` → `b` (`a.b`). Ordinary
unqualified and nested names are unchanged.

`ordinal_position` is validated as an exact JSON decimal integer rather than a
rounded `Double`. Fractional values such as `9007199254740992.5` and
`1.00000000000000000001` are rejected, while `1.2e1`, `-0.0`, and `1e400` are
accepted as mathematically integral values. Programmatic `Json` callers should
parse with `preserve_number_repr=true` when exact decimal text beyond `Double`
precision must be retained.

## Output and exit codes

The report schema is `moonlineage.schema-compatibility.v1`:

```json
{
  "schema": "moonlineage.schema-compatibility.v1",
  "compatible": false,
  "severity": "breaking",
  "changes": [
    {
      "kind": "type_changed",
      "severity": "breaking",
      "field": "order_id",
      "before_type": "LONG",
      "after_type": "STRING"
    }
  ]
}
```

The command writes the report to stdout and uses these exit codes:

| Exit code | Meaning |
| --- | --- |
| `0` | Compatible, including warnings |
| `2` | Invalid JSON, JSON nesting beyond 256 levels, duplicate field, missing or deleted schema facet, mismatched dataset identity, or bad arguments |
| `3` | At least one breaking change |

Duplicate field names and malformed JSON are rejected before comparison because
their meaning is ambiguous.

## CI example

```bash
moon run cmd/main -- schema-check old.json new.json > compatibility.json
```

A nonzero exit blocks the job. Teams can archive `compatibility.json` as review
evidence or transform the stable schema into their own reporting format.

## Limitations

- Field additions are treated as compatible at the schema-contract level.
  Consumer-specific required-write behavior remains the caller's responsibility.
- Ordinal position and field description changes are preserved by event
  round-trips but do not change compatibility severity.
- This policy is not a replacement for data-contract tests that inspect actual
  values and downstream query behavior.

## Independent verification

`scripts/verify_schema_oracle.py` generates 20 deterministic nested schema
transitions, computes expected change multisets and severity independently in
Python, verifies CLI exit codes and JSON reports, and is part of CI.
`scripts/verify_schema_scale.py` additionally validates a 30,000-field schema
within the 1 MiB event-line bound through validation, lossless round-trip,
no-op compatibility, and duplicate rejection with a timeout guard.
