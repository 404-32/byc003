# OpenLineage interoperability fixtures

MoonLineage targets:

- OpenLineage core schema `2.0.2`
- `SchemaDatasetFacet` `1.2.0`
- `openlineage-python` `1.55.0` as the pinned consumer

`run-event.json` exercises all event-level facet containers, custom extension
properties, required facet metadata, output schema metadata, and nested schema
fields.

The CI pipeline performs a MoonLineage round trip and then runs:

```bash
python scripts/verify_openlineage.py \
  compat/run-event.json \
  _build/compat/run-event.roundtrip.json
```

The verifier checks the official JSON Schema, reconstructs the event through
the official Python consumer models, and requires semantic JSON equality
between the input and MoonLineage output.
