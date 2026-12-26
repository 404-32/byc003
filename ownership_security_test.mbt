///|
test "dedup fingerprints ignore JSON key order and numeric spelling" {
  let run_a =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-18T10:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"11111111-1111-4111-8111-111111111111"},"job":{"namespace":"check","name":"dedup"},"x-number":120,"x-object":{"a":1,"b":2}}
  let run_b =
    #|{"x-object":{"b":2.0,"a":1.0},"x-number":120.0,"job":{"name":"dedup","namespace":"check"},"run":{"runId":"11111111-1111-4111-8111-111111111111"},"schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","producer":"https://example.com/producer","eventTime":"2026-12-18T10:00:00Z","eventType":"COMPLETE"}
  let dataset_a =
    #|{"eventTime":"2026-12-18T10:01:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/DatasetEvent","dataset":{"namespace":"check","name":"dataset","x-meta":{"a":1,"b":2}}}
  let dataset_b =
    #|{"dataset":{"x-meta":{"b":2.0,"a":1.0},"name":"dataset","namespace":"check"},"schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/DatasetEvent","producer":"https://example.com/producer","eventTime":"2026-12-18T10:01:00Z"}
  let job_a =
    #|{"eventTime":"2026-12-18T10:02:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent","job":{"namespace":"check","name":"job","x-meta":{"a":1,"b":2}}}
  let job_b =
    #|{"job":{"x-meta":{"b":2.0,"a":1.0},"name":"job","namespace":"check"},"schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent","producer":"https://example.com/producer","eventTime":"2026-12-18T10:02:00Z"}
  let graph = @moonlineage.LineageGraph::new()
  let events = [
    @moonlineage.decode_openlineage_event_text(run_a).unwrap(),
    @moonlineage.decode_openlineage_event_text(run_b).unwrap(),
    @moonlineage.decode_openlineage_event_text(dataset_a).unwrap(),
    @moonlineage.decode_openlineage_event_text(dataset_b).unwrap(),
    @moonlineage.decode_openlineage_event_text(job_a).unwrap(),
    @moonlineage.decode_openlineage_event_text(job_b).unwrap(),
  ]
  for event in events {
    graph.apply_openlineage_event(event)
  }
  assert_eq(graph.loaded_event_count(), 3)
  assert_eq(graph.event_count(), 1)
  assert_eq(graph.source_events().length(), 3)
}

///|
test "dedup preserves exact large and underflow numeric values" {
  let prefix = "{\"eventType\":\"COMPLETE\",\"eventTime\":\"2026-12-19T10:00:00Z\",\"producer\":\"https://example.com/producer\",\"schemaURL\":\"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent\",\"run\":{\"runId\":\"11111111-1111-4111-8111-111111111111\"},\"job\":{\"namespace\":\"check\",\"name\":\"large\"},\"x\":"
  let values = [
    "9007199254740992", "9007199254740993", "9007199254740992.0", "1e-400", "0",
    "-0.00", "1e20", "100000000000000000000",
  ]
  let graph = @moonlineage.LineageGraph::new()
  for value in values {
    graph.apply_openlineage_event(
      @moonlineage.decode_openlineage_event_text(prefix + value + "}").unwrap(),
    )
  }
  assert_eq(graph.loaded_event_count(), 5)
  assert_eq(graph.event_count(), 5)
  assert_eq(graph.source_events().length(), 5)
  let snapshot = graph.snapshot_json_text()
  assert_true(snapshot.contains("\"x\":9007199254740992"))
  assert_true(snapshot.contains("\"x\":9007199254740993"))
  assert_true(snapshot.contains("\"x\":1e-400"))
  assert_true(snapshot.contains("\"x\":1e20"))
}

///|
test "dedup handles parsed numbers whose Double approximations overflow" {
  let prefix = "{\"eventType\":\"COMPLETE\",\"eventTime\":\"2026-12-19T10:00:00Z\",\"producer\":\"https://example.com/producer\",\"schemaURL\":\"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent\",\"run\":{\"runId\":\"11111111-1111-4111-8111-111111111111\"},\"job\":{\"namespace\":\"check\",\"name\":\"overflow\"},\"x\":"
  let graph = @moonlineage.LineageGraph::new()
  for value in ["1e400", "2e400", "10e399"] {
    graph.apply_openlineage_event(
      @moonlineage.decode_openlineage_event_text(prefix + value + "}").unwrap(),
    )
  }
  assert_eq(graph.loaded_event_count(), 2)
  assert_eq(graph.event_count(), 2)
  let snapshot = graph.snapshot_json_text()
  assert_true(snapshot.contains("\"x\":1e400"))
  assert_true(snapshot.contains("\"x\":2e400"))

  let raw = StringBuilder()
  raw.write("0.")
  let mut index = 0
  while index < 99_999 {
    raw.write_char('0')
    index += 1
  }
  raw.write_char('1')
  raw.write_char('e')
  raw.write_char('1')
  index = 0
  while index < 10_000 {
    raw.write_char('0')
    index += 1
  }
  let canonical = StringBuilder()
  canonical.write("1e")
  index = 0
  while index < 9_995 {
    canonical.write_char('9')
    index += 1
  }
  canonical.write("00000")
  let huge_graph = @moonlineage.LineageGraph::new()
  for value in [raw.to_string(), canonical.to_string()] {
    huge_graph.apply_openlineage_event(
      @moonlineage.decode_openlineage_event_text(prefix + value + "}").unwrap(),
    )
  }
  assert_eq(huge_graph.loaded_event_count(), 1)
  assert_eq(huge_graph.event_count(), 1)
}

///|
test "public event and snapshot views cannot mutate graph state" {
  let event = sample_event()
  let graph = @moonlineage.LineageGraph::new()
  ignore(graph.ingest([event]))
  let before = graph.snapshot_json_text()
  event.inputs.clear()
  event.outputs.clear()
  event.run_facets.set("late", Json::string("mutation"))
  assert_eq(graph.snapshot_json_text(), before)
  let exposed = graph.source_events()
  match exposed[0] {
    Run(view) => {
      view.inputs.clear()
      view.outputs.clear()
      view.run_facets.set("late", Json::string("view-mutation"))
    }
    _ => fail("expected a RunEvent source view")
  }
  assert_eq(graph.snapshot_json_text(), before)

  let dataset_event = @moonlineage.decode_dataset_event(
    @json.parse(
      (
        #|{"eventTime":"2026-12-18T11:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/DatasetEvent","dataset":{"namespace":"check","name":"dataset","x-meta":{"owner":"before"}}}
      ),
    ),
  ).unwrap()
  let dataset_graph = @moonlineage.LineageGraph::new()
  dataset_graph.apply_dataset_event(dataset_event)
  let dataset_before = dataset_graph.snapshot_json_text()
  dataset_event.dataset.extensions.set("late", Json::string("mutation"))
  assert_eq(dataset_graph.snapshot_json_text(), dataset_before)
  let dataset_views = dataset_graph.source_events()
  match dataset_views[0] {
    Dataset(view) =>
      view.dataset.extensions.set("late", Json::string("view-mutation"))
    _ => fail("expected a DatasetEvent source view")
  }
  assert_eq(dataset_graph.snapshot_json_text(), dataset_before)

  let job_event = @moonlineage.decode_job_event(
    @json.parse(
      (
        #|{"eventTime":"2026-12-18T12:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent","job":{"namespace":"check","name":"job","x-job":{"owner":"before"}},"inputs":[{"namespace":"check","name":"input"}],"outputs":[{"namespace":"check","name":"output"}]}
      ),
    ),
  ).unwrap()
  let job_graph = @moonlineage.LineageGraph::new()
  job_graph.apply_job_event(job_event)
  let job_before = job_graph.snapshot_json_text()
  job_event.inputs.clear()
  job_event.outputs.clear()
  job_event.job_extensions.set("late", Json::string("mutation"))
  assert_eq(job_graph.snapshot_json_text(), job_before)
  let job_views = job_graph.source_events()
  match job_views[0] {
    Job(view) => {
      view.inputs.clear()
      view.outputs.clear()
      view.job_extensions.set("late", Json::string("view-mutation"))
    }
    _ => fail("expected a JobEvent source view")
  }
  assert_eq(job_graph.snapshot_json_text(), job_before)

  let mutable_ref = @moonlineage.DatasetRef::new(
    @moonlineage.DatasetId::new("check", "mutable-reference"),
  )
  let graph_with_ref = @moonlineage.LineageGraph::new()
  ignore(
    graph_with_ref.apply(
      @moonlineage.LineageEvent::new(
        "2026-12-18T13:00:00Z",
        "https://example.com/producer",
        @moonlineage.Complete,
        "22222222-2222-4222-8222-222222222222",
        @moonlineage.JobId::new("check", "copies-reference"),
        [mutable_ref],
        [],
      ),
    ),
  )
  let ref_before = graph_with_ref.snapshot_json_text()
  mutable_ref.facets.set("late", Json::string("reference-mutation"))
  assert_eq(graph_with_ref.snapshot_json_text(), ref_before)
}

///|
test "LineageEvent::new detaches caller-owned nested datasets" {
  let producer = "https://example.com/producer"
  let input = @moonlineage.DatasetRef::new(
    @moonlineage.DatasetId::new("check", "new-input"),
  )
  let struct_field = @moonlineage.SchemaField::new("payload", "STRUCT", false)
  struct_field.children.push(@moonlineage.SchemaField::new("id", "LONG", false))
  let schema_input = @moonlineage.DatasetRef::with_schema(input.id, [
    struct_field,
  ])
  let event = @moonlineage.LineageEvent::new(
    "2026-12-21T10:00:00Z",
    producer,
    @moonlineage.Complete,
    "74444444-4444-4444-8444-444444444444",
    @moonlineage.JobId::new("check", "new-detach"),
    [schema_input],
    [input],
  )
  schema_input.schema.clear()
  schema_input.facets.set("late", Json::string("input-mutation"))
  input.facets.set("late", Json::string("output-mutation"))
  assert_eq(event.inputs.length(), 1)
  assert_eq(event.inputs[0].schema.length(), 1)
  assert_eq(event.inputs[0].schema[0].children.length(), 1)
  assert_eq(event.inputs[0].schema[0].children[0].name, "id")
  assert_true(event.inputs[0].facets.get("late") is None)
  assert_true(event.outputs[0].facets.get("late") is None)
}

///|
test "programmatic nested schema fields survive OpenLineage round trip" {
  let struct_field = @moonlineage.SchemaField::new("address", "STRUCT", false)
  let geo = @moonlineage.SchemaField::new("geo", "STRUCT", true)
  geo.children.push(@moonlineage.SchemaField::new("lat", "DECIMAL", false))
  struct_field.children.push(
    @moonlineage.SchemaField::new("zip", "STRING", true),
  )
  struct_field.children.push(geo)
  let output = @moonlineage.DatasetRef::with_schema(
    @moonlineage.DatasetId::new("check", "nested-schema"),
    [struct_field],
  )
  let event = @moonlineage.LineageEvent::new(
    "2026-12-21T10:01:00Z",
    "https://example.com/producer",
    @moonlineage.Complete,
    "75555555-5555-4555-8555-555555555555",
    @moonlineage.JobId::new("check", "nested-roundtrip"),
    [],
    [output],
  )
  let decoded = @moonlineage.decode_run_event_text(
    @moonlineage.encode_run_event_text(event),
  ).unwrap()
  let address = decoded.outputs[0].schema[0]
  assert_eq(address.name, "address")
  assert_eq(address.children.length(), 2)
  assert_eq(address.children[0].name, "zip")
  assert_eq(address.children[0].nullable, Some(true))
  assert_eq(address.children[1].name, "geo")
  assert_eq(address.children[1].children.length(), 1)
  assert_eq(address.children[1].children[0].name, "lat")
}

///|
test "updated nested schema children replace stale raw facet fields" {
  let source =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-21T10:02:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"76666666-6666-4666-8666-666666666666"},"job":{"namespace":"check","name":"nested-update"},"outputs":[{"namespace":"check","name":"nested-update","facets":{"schema":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-2-0/SchemaDatasetFacet.json#/$defs/SchemaDatasetFacet","fields":[{"name":"payload","type":"STRUCT","description":"top-meta","ordinal_position":1,"fields":[{"name":"keep","type":"LONG","description":"keep-meta","ordinal_position":1},{"name":"retired","type":"STRING","description":"retired-meta","ordinal_position":2}]}]}}}]}
  let event = @moonlineage.decode_run_event_text(source).unwrap()
  let children = event.outputs[0].schema[0].children
  children.clear()
  children.push(@moonlineage.SchemaField::new("keep", "LONG", false))
  children.push(@moonlineage.SchemaField::new("replace", "DECIMAL", true))
  let encoded = @moonlineage.encode_run_event_text(event)
  assert_true(encoded.contains("\"description\":\"top-meta\""))
  assert_true(encoded.contains("\"description\":\"keep-meta\""))
  assert_false(encoded.contains("retired-meta"))
  let decoded = @moonlineage.decode_run_event_text(encoded).unwrap()
  let payload = decoded.outputs[0].schema[0]
  assert_eq(payload.children.length(), 2)
  assert_eq(payload.children[0].name, "keep")
  assert_eq(payload.children[1].name, "replace")
  assert_eq(payload.children[1].data_type, "DECIMAL")
  assert_eq(payload.children[1].nullable, Some(true))
}

///|
test "clearing decoded schema replaces stale persisted fields" {
  let source =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-22T21:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"79999999-9999-4999-8999-999999999999"},"job":{"namespace":"check","name":"cleared-schema"},"outputs":[{"namespace":"check","name":"cleared-schema","facets":{"schema":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-2-0/SchemaDatasetFacet.json#/$defs/SchemaDatasetFacet","custom":"keep","fields":[{"name":"legacy","type":"STRING","description":"old-meta"}]}}}]}
  let event = @moonlineage.decode_run_event_text(source).unwrap()
  assert_eq(event.outputs[0].schema.length(), 1)
  event.outputs[0].schema.clear()
  let encoded = @moonlineage.encode_run_event_text(event)
  assert_true(encoded.contains("\"custom\":\"keep\""))
  assert_false(encoded.contains("old-meta"))
  assert_false(encoded.contains("\"name\":\"legacy\""))
  let decoded = @moonlineage.decode_run_event_text(encoded).unwrap()
  assert_eq(decoded.outputs[0].schema.length(), 0)
  let graph = @moonlineage.LineageGraph::new()
  assert_true(graph.apply(event))
  let replayed = @moonlineage.replay_snapshot_json_text(
    graph.snapshot_json_text(),
  ).unwrap()
  match replayed.source_events()[0] {
    @moonlineage.Run(replayed_event) =>
      assert_eq(replayed_event.outputs[0].schema.length(), 0)
    _ => fail("snapshot must preserve the cleared RunEvent")
  }
}

///|
test "reviving a deleted schema facet clears deletion state" {
  let source =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-22T21:01:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"7aaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"},"job":{"namespace":"check","name":"revived-schema"},"outputs":[{"namespace":"check","name":"revived-schema","facets":{"schema":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-2-0/SchemaDatasetFacet.json#/$defs/SchemaDatasetFacet","_deleted":true,"custom":"keep","fields":[]}}}]}
  let event = @moonlineage.decode_run_event_text(source).unwrap()
  assert_eq(event.outputs[0].schema.length(), 0)
  let deleted = @moonlineage.encode_run_event_text(event)
  assert_true(deleted.contains("\"_deleted\":true"))
  event.outputs[0].schema.push(
    @moonlineage.SchemaField::new("fresh", "LONG", false),
  )
  let active = @moonlineage.encode_run_event_text(event)
  assert_false(active.contains("\"_deleted\":true"))
  assert_true(active.contains("\"custom\":\"keep\""))
  let decoded = @moonlineage.decode_run_event_text(active).unwrap()
  assert_eq(decoded.outputs[0].schema.length(), 1)
  assert_eq(decoded.outputs[0].schema[0].name, "fresh")
}

///|
test "adding datasets to decoded sparse events persists in encoding" {
  let run_source =
    #|{"eventType":"START","eventTime":"2026-12-22T21:02:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"7bbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"},"job":{"namespace":"check","name":"sparse-run"}}
  let run_event = @moonlineage.decode_run_event_text(run_source).unwrap()
  assert_eq(run_event.inputs.length(), 0)
  assert_eq(run_event.outputs.length(), 0)
  let dataset = @moonlineage.DatasetRef::new(
    @moonlineage.DatasetId::new("check", "added"),
  )
  run_event.inputs.push(dataset)
  let run_decoded = @moonlineage.decode_run_event_text(
    @moonlineage.encode_run_event_text(run_event),
  ).unwrap()
  assert_eq(run_decoded.inputs.length(), 1)
  assert_eq(run_decoded.inputs[0].id.name(), "added")
  let graph = @moonlineage.LineageGraph::new()
  assert_true(graph.apply(run_event))
  let replayed = @moonlineage.replay_snapshot_json_text(
    graph.snapshot_json_text(),
  ).unwrap()
  match replayed.source_events()[0] {
    @moonlineage.Run(value) => assert_eq(value.inputs.length(), 1)
    _ => fail("snapshot must preserve the sparse RunEvent addition")
  }

  let job_source =
    #|{"eventTime":"2026-12-22T21:03:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent","job":{"namespace":"check","name":"sparse-job"}}
  let job_event = @moonlineage.decode_openlineage_event_text(job_source).unwrap()
  match job_event {
    @moonlineage.Job(value) => value.outputs.push(dataset)
    _ => fail("expected a JobEvent")
  }
  let job_decoded = @moonlineage.decode_openlineage_event_text(
    @moonlineage.encode_openlineage_event_text(job_event),
  ).unwrap()
  match job_decoded {
    @moonlineage.Job(value) => {
      assert_eq(value.outputs.length(), 1)
      assert_eq(value.outputs[0].id.name(), "added")
    }
    _ => fail("encoded JobEvent lost its added output")
  }
}

///|
test "contains_dataset distinguishes referenced and unknown datasets" {
  let graph = @moonlineage.LineageGraph::new()
  let raw = @moonlineage.DatasetId::new("s3", "raw/orders")
  let curated = @moonlineage.DatasetId::new("s3", "curated/orders")
  let unknown = @moonlineage.DatasetId::new("s3", "unknown")
  assert_false(graph.contains_dataset(raw))
  ignore(graph.apply(sample_event()))
  assert_true(graph.contains_dataset(raw))
  assert_true(graph.contains_dataset(curated))
  assert_false(graph.contains_dataset(unknown))
  let dataset_event = @moonlineage.decode_dataset_event(
    @json.parse(
      (
        #|{"eventTime":"2026-12-21T10:03:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/DatasetEvent","dataset":{"namespace":"s3","name":"catalog-only"}}
      ),
    ),
  ).unwrap()
  graph.apply_dataset_event(dataset_event)
  assert_true(
    graph.contains_dataset(@moonlineage.DatasetId::new("s3", "catalog-only")),
  )
}

///|
test "schema diff escapes literal dots and backslashes in field names" {
  let literal_dot_before = @moonlineage.SchemaField::new("a.b", "LONG", false)
  let literal_backslash_before = @moonlineage.SchemaField::new(
    "a\\b", "LONG", false,
  )
  let parent_before = @moonlineage.SchemaField::new("a", "STRUCT", false)
  parent_before.children.push(@moonlineage.SchemaField::new("b", "LONG", false))
  let literal_dot_after = @moonlineage.SchemaField::new("a.b", "STRING", false)
  let literal_backslash_after = @moonlineage.SchemaField::new(
    "a\\b", "STRING", false,
  )
  let parent_after = @moonlineage.SchemaField::new("a", "STRUCT", false)
  parent_after.children.push(
    @moonlineage.SchemaField::new("b", "STRING", false),
  )
  let changes = @moonlineage.diff_schema(
    [literal_dot_before, literal_backslash_before, parent_before],
    [literal_dot_after, literal_backslash_after, parent_after],
  )
  let paths = []
  for change in changes {
    match change {
      @moonlineage.TypeChanged(path, _, _) => paths.push(path)
      _ => fail("expected only type changes")
    }
  }
  assert_eq(paths, ["a\\.b", "a\\\\b", "a.b"])
}

///|
test "known leap seconds sort correctly and illegal positions are rejected" {
  let before = @moonlineage.parse_event_time("2016-12-31T23:59:59Z")
  let leap = @moonlineage.parse_event_time("2016-12-31T23:59:60Z")
  let leap_with_offset = @moonlineage.parse_event_time(
    "2017-01-01T00:59:60+01:00",
  )
  let after = @moonlineage.parse_event_time("2017-01-01T00:00:00Z")
  assert_true(before < leap)
  assert_true(leap < after)
  assert_eq(leap, leap_with_offset)
  for
    known_date in [
      "1972-06-30", "1972-12-31", "1973-12-31", "1974-12-31", "1975-12-31", "1976-12-31",
      "1977-12-31", "1978-12-31", "1979-12-31", "1981-06-30", "1982-06-30", "1983-06-30",
      "1985-06-30", "1987-12-31", "1989-12-31", "1990-12-31", "1992-06-30", "1993-06-30",
      "1994-06-30", "1995-12-31", "1997-06-30", "1998-12-31", "2005-12-31", "2008-12-31",
      "2012-06-30", "2015-06-30", "2016-12-31",
    ] {
    assert_true(
      @moonlineage.parse_event_time("\{known_date}T23:59:60Z")
      is @moonlineage.Instant(_, _),
    )
  }
  for
    invalid in [
      "2026-12-01T12:34:60Z", "2026-12-31T23:59:60Z", "2016-12-31T12:34:60Z", "2016-12-30T23:59:60Z",
      "2017-01-01T00:59:60Z",
    ] {
    assert_true(@moonlineage.parse_event_time(invalid) is @moonlineage.Invalid)
  }
  let graph = @moonlineage.LineageGraph::new()
  let job = @moonlineage.JobId::new("check", "leap-second")
  ignore(
    graph.apply(
      @moonlineage.LineageEvent::new(
        "2017-01-01T00:00:00Z",
        "https://example.com/producer",
        @moonlineage.Complete,
        "77777777-7777-4777-8777-777777777777",
        job,
        [],
        [],
      ),
    ),
  )
  ignore(
    graph.apply(
      @moonlineage.LineageEvent::new(
        "2016-12-31T23:59:60Z",
        "https://example.com/producer",
        @moonlineage.Running,
        "77777777-7777-4777-8777-777777777777",
        job,
        [],
        [],
      ),
    ),
  )
  let status = graph.job_status(job).unwrap()
  assert_eq(status.lifecycle_state, @moonlineage.Succeeded)
  assert_eq(status.active_runs, 0)
  assert_eq(status.latest_event_type, Some(@moonlineage.Complete))
  assert_eq(status.latest_event_time, Some("2017-01-01T00:00:00Z"))
}

///|
test "UUID case variants share one run identity and preserve source events" {
  let lower = "abcdef01-2345-4678-8abc-0123456789ab"
  let upper = "ABCDEF01-2345-4678-8ABC-0123456789AB"
  let job = @moonlineage.JobId::new("check", "uuid-case")
  let graph = @moonlineage.LineageGraph::new()
  let start_accepted = graph.apply(
    @moonlineage.LineageEvent::new(
      "2026-12-20T10:00:00Z",
      "https://example.com/producer",
      @moonlineage.Start,
      lower,
      job,
      [],
      [],
    ),
  )
  let duplicate_start_accepted = graph.apply(
    @moonlineage.LineageEvent::new(
      "2026-12-20T10:00:00Z",
      "https://example.com/producer",
      @moonlineage.Start,
      upper,
      job,
      [],
      [],
    ),
  )
  let complete_accepted = graph.apply(
    @moonlineage.LineageEvent::new(
      "2026-12-20T10:01:00Z",
      "https://example.com/producer",
      @moonlineage.Complete,
      upper,
      job,
      [],
      [],
    ),
  )
  assert_true(start_accepted)
  assert_false(duplicate_start_accepted)
  assert_true(complete_accepted)
  assert_eq(graph.loaded_event_count(), 2)
  let status = graph.job_status(job).unwrap()
  assert_eq(status.lifecycle_state, @moonlineage.Succeeded)
  assert_eq(status.active_runs, 0)
  assert_eq(status.current_run_id, Some(lower))
  assert_true(graph.run_status(upper, job) is Some(_))
  assert_true(graph.run_status(lower, job) is Some(_))
  let preserved = []
  for source in graph.source_events() {
    match source {
      Run(view) => preserved.push(view.run_id)
      _ => fail("expected only RunEvent source views")
    }
  }
  assert_eq(preserved, [lower, upper])
  let snapshot = graph.snapshot_json_text()
  let replayed = @moonlineage.replay_snapshot_json_text(snapshot).unwrap()
  assert_eq(replayed.snapshot_json_text(), snapshot)
  let replayed_status = replayed.job_status(job).unwrap()
  assert_eq(replayed_status.lifecycle_state, @moonlineage.Succeeded)
  assert_eq(replayed_status.active_runs, 0)
}

///|
test "same canonical Run UUID cannot be reassigned to another job" {
  let lower = "abcdef01-2345-4678-8abc-0123456789ab"
  let upper = "ABCDEF01-2345-4678-8ABC-0123456789AB"
  let job_a = @moonlineage.JobId::new("check", "uuid-owner-a")
  let job_b = @moonlineage.JobId::new("check", "uuid-owner-b")
  let graph = @moonlineage.LineageGraph::new()
  let start = @moonlineage.LineageEvent::new(
    "2026-12-20T10:00:00Z",
    "https://example.com/producer",
    @moonlineage.Start,
    lower,
    job_a,
    [],
    [],
  )
  let conflicting_complete = @moonlineage.LineageEvent::new(
    "2026-12-20T10:01:00Z",
    "https://example.com/producer",
    @moonlineage.Complete,
    upper,
    job_b,
    [],
    [],
  )
  assert_true(graph.apply(start))
  match
    graph.apply_openlineage_event_checked(
      @moonlineage.Run(conflicting_complete),
    ) {
    Ok(_) => fail("expected cross-job Run UUID reuse to fail")
    Err(message) =>
      assert_true(message.contains("already associated with another job"))
  }
  assert_false(graph.apply(conflicting_complete))
  assert_eq(graph.event_count(), 1)
  assert_eq(graph.loaded_event_count(), 1)
  assert_eq(graph.job_count(), 1)
  assert_true(graph.job_status(job_b) is None)
  let status_a = graph.job_status(job_a).unwrap()
  assert_eq(status_a.lifecycle_state, @moonlineage.Active)
  assert_eq(status_a.active_runs, 1)
}

///|
test "standard facet UUID references share event identity without altering custom facets" {
  let parent_upper =
    #|{"eventType":"START","eventTime":"2026-12-25T15:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"21111111-1111-4111-8111-111111111111","facets":{"parent":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-2-0/ParentRunFacet.json#/$defs/ParentRunFacet","run":{"runId":"2AAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA","facets":{"jobDependencies":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-0-1/JobDependenciesRunFacet.json#/$defs/JobDependenciesRunFacet","upstream":[{"job":{"namespace":"parent-up","name":"job"},"run":{"runId":"2ABABABA-ABAB-4ABA-8ABA-ABABABABABAB"}}]}}},"job":{"namespace":"parent","name":"job"},"root":{"run":{"runId":"2BBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB"},"job":{"namespace":"root","name":"job"}}}}},"job":{"namespace":"check","name":"facet-uuid-case"}}
  let parent_lower =
    #|{"eventType":"START","eventTime":"2026-12-25T15:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"21111111-1111-4111-8111-111111111111","facets":{"parent":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-2-0/ParentRunFacet.json#/$defs/ParentRunFacet","run":{"runId":"2aaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","facets":{"jobDependencies":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-0-1/JobDependenciesRunFacet.json#/$defs/JobDependenciesRunFacet","upstream":[{"job":{"namespace":"parent-up","name":"job"},"run":{"runId":"2abababa-abab-4aba-8aba-abababababab"}}]}}},"job":{"namespace":"parent","name":"job"},"root":{"run":{"runId":"2bbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"},"job":{"namespace":"root","name":"job"}}}}},"job":{"namespace":"check","name":"facet-uuid-case"}}
  let dependencies_upper =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-25T15:01:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"22222222-2222-4222-8222-222222222222","facets":{"jobDependencies":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-0-1/JobDependenciesRunFacet.json#/$defs/JobDependenciesRunFacet","upstream":[{"job":{"namespace":"up","name":"job"},"run":{"runId":"2CCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC"}}],"downstream":[{"job":{"namespace":"down","name":"job"},"run":{"runId":"2DDDDDDD-DDDD-4DDD-8DDD-DDDDDDDDDDDD"}}]}}},"job":{"namespace":"check","name":"facet-dependencies"}}
  let dependencies_lower =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-25T15:01:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"22222222-2222-4222-8222-222222222222","facets":{"jobDependencies":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-0-1/JobDependenciesRunFacet.json#/$defs/JobDependenciesRunFacet","upstream":[{"job":{"namespace":"up","name":"job"},"run":{"runId":"2ccccccc-cccc-4ccc-8ccc-cccccccccccc"}}],"downstream":[{"job":{"namespace":"down","name":"job"},"run":{"runId":"2ddddddd-dddd-4ddd-8ddd-dddddddddddd"}}]}}},"job":{"namespace":"check","name":"facet-dependencies"}}
  let lineage_job_upper =
    #|{"eventTime":"2026-12-25T15:02:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent","job":{"namespace":"check","name":"facet-lineage-job","facets":{"lineage":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-0-0/LineageFacet.json#/$defs/LineageJobFacet","entries":[{"type":"JOB","runId":"2EEEEEEE-EEEE-4EEE-8EEE-EEEEEEEEEEEE","inputs":[{"type":"JOB","runId":"2FFFFFFF-FFFF-4FFF-8FFF-FFFFFFFFFFFF"}]}]}}}}
  let lineage_job_lower =
    #|{"eventTime":"2026-12-25T15:02:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent","job":{"namespace":"check","name":"facet-lineage-job","facets":{"lineage":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-0-0/LineageFacet.json#/$defs/LineageJobFacet","entries":[{"type":"JOB","runId":"2eeeeeee-eeee-4eee-8eee-eeeeeeeeeeee","inputs":[{"type":"JOB","runId":"2fffffff-ffff-4fff-8fff-ffffffffffff"}]}]}}}}
  let graph = @moonlineage.LineageGraph::new()
  let parent_upper_event = @moonlineage.decode_openlineage_event_text(
    parent_upper,
  ).unwrap()
  graph.apply_openlineage_event(parent_upper_event)
  assert_eq(graph.loaded_event_count(), 1)
  graph.apply_openlineage_event(
    @moonlineage.decode_openlineage_event_text(parent_lower).unwrap(),
  )
  assert_eq(graph.loaded_event_count(), 1)
  let parent_spellings = match graph.source_events()[0] {
    @moonlineage.Run(event) =>
      event.run_facets.get("parent").unwrap().stringify()
    _ => fail("expected a parent-facet RunEvent")
  }
  assert_true(parent_spellings.contains("2AAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA"))
  assert_true(parent_spellings.contains("2BBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB"))
  graph.apply_openlineage_event(
    @moonlineage.decode_openlineage_event_text(dependencies_upper).unwrap(),
  )
  assert_eq(graph.loaded_event_count(), 2)
  graph.apply_openlineage_event(
    @moonlineage.decode_openlineage_event_text(dependencies_lower).unwrap(),
  )
  assert_eq(graph.loaded_event_count(), 2)
  graph.apply_openlineage_event(
    @moonlineage.decode_openlineage_event_text(lineage_job_upper).unwrap(),
  )
  assert_eq(graph.loaded_event_count(), 3)
  graph.apply_openlineage_event(
    @moonlineage.decode_openlineage_event_text(lineage_job_lower).unwrap(),
  )
  assert_eq(graph.loaded_event_count(), 3)
  let snapshot = graph.snapshot_json_text()
  let replayed = @moonlineage.replay_snapshot_json_text(snapshot).unwrap()
  assert_eq(replayed.loaded_event_count(), 3)
  assert_eq(replayed.snapshot_json_text(), snapshot)

  let lineage_dataset_upper =
    #|{"eventTime":"2026-12-25T15:03:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/DatasetEvent","dataset":{"namespace":"check","name":"facet-lineage-dataset","facets":{"lineage":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-0-0/LineageFacet.json#/$defs/LineageDatasetFacet","inputs":[{"type":"JOB","runId":"3AAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA"}]}}}}
  let lineage_dataset_lower =
    #|{"eventTime":"2026-12-25T15:03:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/DatasetEvent","dataset":{"namespace":"check","name":"facet-lineage-dataset","facets":{"lineage":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-0-0/LineageFacet.json#/$defs/LineageDatasetFacet","inputs":[{"type":"JOB","runId":"3aaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"}]}}}}
  let dataset_graph = @moonlineage.LineageGraph::new()
  dataset_graph.apply_openlineage_event(
    @moonlineage.decode_openlineage_event_text(lineage_dataset_upper).unwrap(),
  )
  dataset_graph.apply_openlineage_event(
    @moonlineage.decode_openlineage_event_text(lineage_dataset_lower).unwrap(),
  )
  assert_eq(dataset_graph.loaded_event_count(), 1)

  let custom_upper =
    #|{"eventType":"START","eventTime":"2026-12-25T15:04:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"23333333-3333-4333-8333-333333333333","facets":{"custom":{"_producer":"https://example.com/producer","_schemaURL":"https://example.com/facets/CustomFacet.json#/$defs/CustomFacet","runId":"3BBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB"}}},"job":{"namespace":"check","name":"opaque-custom-facet"}}
  let custom_lower =
    #|{"eventType":"START","eventTime":"2026-12-25T15:04:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"23333333-3333-4333-8333-333333333333","facets":{"custom":{"_producer":"https://example.com/producer","_schemaURL":"https://example.com/facets/CustomFacet.json#/$defs/CustomFacet","runId":"3bbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"}}},"job":{"namespace":"check","name":"opaque-custom-facet"}}
  let custom_graph = @moonlineage.LineageGraph::new()
  custom_graph.apply_openlineage_event(
    @moonlineage.decode_openlineage_event_text(custom_upper).unwrap(),
  )
  custom_graph.apply_openlineage_event(
    @moonlineage.decode_openlineage_event_text(custom_lower).unwrap(),
  )
  assert_eq(custom_graph.loaded_event_count(), 2)
}

///|
test "column lineage preserves mixed-case identifiers with case-insensitive resolution" {
  let report = parse_column_report(
    (
      #|SELECT O.OrderID AS OrderID, o.Amount AS amount FROM RawOrders AS O INNER JOIN Customers AS C ON o.CustomerID = c.CustomerID
    ),
  )
  assert_eq(report.source_tables, ["RawOrders", "Customers"])
  assert_eq(report.outputs.length(), 2)
  assert_eq(report.outputs[0].output, "OrderID")
  assert_eq(report.outputs[0].inputs[0].table, "RawOrders")
  assert_eq(report.outputs[0].inputs[0].column, "OrderID")
  assert_eq(report.outputs[1].output, "amount")
  assert_eq(report.outputs[1].inputs[0].table, "RawOrders")
  assert_eq(report.outputs[1].inputs[0].column, "Amount")

  let union_report = parse_column_report(
    (
      #|SELECT a.OrderID AS OrderID FROM Orders AS a UNION ALL SELECT b.orderid AS orderid FROM Archive AS b
    ),
  )
  assert_eq(union_report.source_tables, ["Orders", "Archive"])
  assert_eq(union_report.outputs.length(), 1)
  assert_eq(union_report.outputs[0].output, "OrderID")
  assert_eq(union_report.outputs[0].inputs.length(), 2)
  assert_eq(union_report.outputs[0].inputs[1].table, "Archive")
  assert_eq(union_report.outputs[0].inputs[1].column, "orderid")

  let duplicate_output =
    #|SELECT a.id AS OrderID, a.id AS orderid FROM Orders AS a
  match @moonlineage.parse_column_lineage_sql(duplicate_output) {
    Ok(_) => fail("case-equivalent duplicate outputs must fail")
    Err(message) => assert_true(message.contains("duplicate output column"))
  }
  let duplicate_alias =
    #|SELECT a.id FROM Orders AS A INNER JOIN Customers AS a ON A.id = a.id
  match @moonlineage.parse_column_lineage_sql(duplicate_alias) {
    Ok(_) => fail("case-equivalent aliases must fail")
    Err(message) => assert_true(message.contains("duplicate source alias"))
  }
}
