///|
test "source_events returns a defensive copy" {
  let graph = @moonlineage.LineageGraph::new()
  ignore(graph.apply(sample_event()))
  let exposed = graph.source_events()
  exposed.clear()
  assert_eq(exposed.length(), 0)
  assert_eq(graph.source_events().length(), 1)
  assert_eq(graph.loaded_event_count(), 1)
  let replayed = @moonlineage.replay_snapshot_json_text(
    graph.snapshot_json_text(),
  ).unwrap()
  assert_eq(replayed.event_count(), 1)
}

///|
test "RunEvent producer requires a valid URI scheme and characters" {
  let sources = [
    (
      #|{"eventType":"COMPLETE","eventTime":"2026-12-15T23:00:00Z","producer":":","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"91111111-1111-4111-8111-111111111111"},"job":{"namespace":"jobs","name":"uri"}}
    ),
    (
      #|{"eventType":"COMPLETE","eventTime":"2026-12-15T23:00:00Z","producer":"1https://example.com","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"91111111-1111-4111-8111-111111111111"},"job":{"namespace":"jobs","name":"uri"}}
    ),
    (
      #|{"eventType":"COMPLETE","eventTime":"2026-12-15T23:00:00Z","producer":"https://example.com/%ZZ","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"91111111-1111-4111-8111-111111111111"},"job":{"namespace":"jobs","name":"uri"}}
    ),
    (
      #|{"eventType":"COMPLETE","eventTime":"2026-12-15T23:00:00Z","producer":"https://example.com/{x}","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"91111111-1111-4111-8111-111111111111"},"job":{"namespace":"jobs","name":"uri"}}
    ),
    (
      #|{"eventType":"COMPLETE","eventTime":"2026-12-15T23:00:00Z","producer":"https://example.com/\nnext","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"91111111-1111-4111-8111-111111111111"},"job":{"namespace":"jobs","name":"uri"}}
    ),
    (
      #|{"eventType":"COMPLETE","eventTime":"2026-12-15T23:00:00Z","producer":"https://example.com:abc","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"91111111-1111-4111-8111-111111111111"},"job":{"namespace":"jobs","name":"uri"}}
    ),
    (
      #|{"eventType":"COMPLETE","eventTime":"2026-12-15T23:00:00Z","producer":"https://example.com/#a#b","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"91111111-1111-4111-8111-111111111111"},"job":{"namespace":"jobs","name":"uri"}}
    ),
    (
      #|{"eventType":"COMPLETE","eventTime":"2026-12-15T23:00:00Z","producer":"https://[2001:db8::1/path","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"91111111-1111-4111-8111-111111111111"},"job":{"namespace":"jobs","name":"uri"}}
    ),
    (
      #|{"eventType":"COMPLETE","eventTime":"2026-12-15T23:00:00Z","producer":"https://user@host@example.com/path","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"91111111-1111-4111-8111-111111111111"},"job":{"namespace":"jobs","name":"uri"}}
    ),
    (
      #|{"eventType":"COMPLETE","eventTime":"2026-12-15T23:00:00Z","producer":"https://[1:2]/","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"91111111-1111-4111-8111-111111111111"},"job":{"namespace":"jobs","name":"uri"}}
    ),
    (
      #|{"eventType":"COMPLETE","eventTime":"2026-12-15T23:00:00Z","producer":"https://[1:2:3:4:5:6:7:8:9]/","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"91111111-1111-4111-8111-111111111111"},"job":{"namespace":"jobs","name":"uri"}}
    ),
    (
      #|{"eventType":"COMPLETE","eventTime":"2026-12-15T23:00:00Z","producer":"https://[::01.2.3.4]/","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"91111111-1111-4111-8111-111111111111"},"job":{"namespace":"jobs","name":"uri"}}
    ),
  ]
  for source in sources {
    match @moonlineage.decode_run_event_text(source) {
      Ok(_) => fail("expected malformed producer URI to fail")
      Err(message) => assert_true(message.contains("expected URI"))
    }
  }
}

///|
test "facet metadata rejects a malformed producer URI" {
  let source =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-15T23:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"92222222-2222-4222-8222-222222222222","facets":{"custom":{"_producer":"1bad:producer","_schemaURL":"https://example.com/facet"}}},"job":{"namespace":"jobs","name":"facet"}}
  match @moonlineage.decode_run_event_text(source) {
    Ok(_) => fail("expected malformed facet producer URI to fail")
    Err(message) => assert_true(message.contains("_producer"))
  }
}

///|
test "valid URN producer round trips unchanged" {
  let source =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-15T23:00:00Z","producer":"urn:example:producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"93333333-3333-4333-8333-333333333333"},"job":{"namespace":"jobs","name":"urn"}}
  let event = @moonlineage.decode_openlineage_event_text(source).unwrap()
  assert_eq(
    @json.parse(@moonlineage.encode_openlineage_event_text(event)),
    @json.parse(source),
  )
  let producers = [
    "https://user:pass@[2001:db8::1]:443/a%20b?x=1&y=2#frag", "https://[v1.fe80::a+en1]:8443/path",
    "https://[::ffff:192.168.1.1]/", "https://[fe80::1%25eth0]/", "file:///tmp/a",
    "git+ssh://git@example.com/repo.git", "mailto:user@example.com",
  ]
  for producer in producers {
    let constructed = @moonlineage.LineageEvent::new(
      "2026-12-15T23:00:00Z",
      producer,
      @moonlineage.Complete,
      "93333333-3333-4333-8333-333333333333",
      @moonlineage.JobId::new("jobs", "uri"),
      [],
      [],
    )
    let decoded = @moonlineage.decode_run_event_text(
      @moonlineage.encode_run_event_text(constructed),
    ).unwrap()
    assert_eq(decoded.producer, producer)
  }
}

///|
test "schema field metadata validates description and ordinal types" {
  let invalid = [
    (
      #|{"fields":[{"name":"id","type":"LONG","description":7}]}
    ),
    (
      #|{"fields":[{"name":"id","type":"LONG","ordinal_position":"first"}]}
    ),
    (
      #|{"fields":[{"name":"id","type":"LONG","ordinal_position":1.5}]}
    ),
  ]
  for source in invalid {
    match @moonlineage.decode_schema_text(source) {
      Ok(_) => fail("expected invalid schema field metadata to fail")
      Err(message) =>
        assert_true(
          message.contains("description") ||
          message.contains("ordinal_position"),
        )
    }
  }
  let valid =
    #|{"fields":[{"name":"id","type":"LONG","description":"primary key","ordinal_position":1}]}
  assert_eq(@moonlineage.decode_schema_text(valid).unwrap().length(), 1)
}

///|
test "deleted schema facet preserves payload without projecting active fields" {
  let source =
    #|{"eventTime":"2026-12-15T23:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/DatasetEvent","dataset":{"namespace":"s3","name":"catalog/orders","facets":{"schema":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-2-0/SchemaDatasetFacet.json#/$defs/SchemaDatasetFacet","_deleted":true,"fields":[{"name":"stale","type":"LONG"}]}}}}
  let event = @moonlineage.decode_openlineage_event_text(source).unwrap()
  match event {
    @moonlineage.Dataset(value) => assert_eq(value.dataset.schema.length(), 0)
    _ => fail("expected DatasetEvent")
  }
  assert_eq(
    @json.parse(@moonlineage.encode_openlineage_event_text(event)),
    @json.parse(source),
  )
}

///|
test "schema text rejects a deleted schema facet instead of inferring removals" {
  let sources = [
    (
      #|{"namespace":"s3","name":"catalog/orders","facets":{"schema":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-2-0/SchemaDatasetFacet.json#/$defs/SchemaDatasetFacet","_deleted":true,"fields":[{"name":"stale","type":"LONG"}]}}}
    ),
    (
      #|{"facets":{"schema":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-2-0/SchemaDatasetFacet.json#/$defs/SchemaDatasetFacet","_deleted":true,"fields":[{"name":"stale","type":"LONG"}]}}}
    ),
  ]
  for source in sources {
    match @moonlineage.decode_schema_text(source) {
      Ok(_) => fail("expected deleted schema facet to be rejected")
      Err(message) => assert_true(message.contains("deleted schema facet"))
    }
  }
  let invalid_flag =
    #|{"facets":{"schema":{"_deleted":"yes","fields":[]}}}
  match @moonlineage.decode_schema_text(invalid_flag) {
    Ok(_) => fail("expected non-boolean schema _deleted flag to fail")
    Err(message) => assert_true(message.contains("_deleted"))
  }
}

///|
test "job and dataset facets reject non-boolean deleted flags" {
  let sources = [
    (
      #|{"eventTime":"2026-12-15T23:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent","job":{"namespace":"jobs","name":"deleted","facets":{"custom":{"_producer":"https://example.com/producer","_schemaURL":"https://example.com/facet","_deleted":"yes"}}}}
    ),
    (
      #|{"eventTime":"2026-12-15T23:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/DatasetEvent","dataset":{"namespace":"s3","name":"catalog/orders","facets":{"custom":{"_producer":"https://example.com/producer","_schemaURL":"https://example.com/facet","_deleted":1}}}}
    ),
  ]
  for source in sources {
    match @moonlineage.decode_openlineage_event_text(source) {
      Ok(_) => fail("expected non-boolean _deleted flag to fail")
      Err(message) => assert_true(message.contains("_deleted"))
    }
  }
}

///|
test "fractional chronology uses nanosecond precision and truncation ties" {
  let job = @moonlineage.JobId::new("orders", "fractional")
  let run_id = "94444444-4444-4444-8444-444444444444"
  let graph = @moonlineage.LineageGraph::new()
  ignore(
    graph.ingest([
      status_event(
        "2026-12-15T10:00:00.123456789Z",
        @moonlineage.Complete,
        run_id,
        job,
      ),
      status_event(
        "2026-12-15T10:00:00.123456788Z",
        @moonlineage.Running,
        run_id,
        job,
      ),
    ]),
  )
  assert_eq(
    graph.job_status(job).unwrap().lifecycle_state,
    @moonlineage.Succeeded,
  )

  let tie_graph = @moonlineage.LineageGraph::new()
  ignore(
    tie_graph.ingest([
      status_event(
        "2026-12-15T10:00:00.1234567899Z",
        @moonlineage.Complete,
        run_id,
        job,
      ),
      status_event(
        "2026-12-15T10:00:00.1234567890Z",
        @moonlineage.Running,
        run_id,
        job,
      ),
    ]),
  )
  assert_eq(
    tie_graph.job_status(job).unwrap().lifecycle_state,
    @moonlineage.Active,
  )
}

///|
test "out-of-order lifecycle events survive a newer OTHER metadata event" {
  let job = @moonlineage.JobId::new("orders", "late_lifecycle")
  let run_id = "95555555-5555-4555-8555-555555555555"

  let start_after_other = @moonlineage.LineageGraph::new()
  ignore(
    start_after_other.ingest([
      status_event("2026-12-16T10:00:00Z", @moonlineage.Other, run_id, job),
      status_event("2026-12-16T09:59:00Z", @moonlineage.Start, run_id, job),
    ]),
  )
  let active = start_after_other.job_status(job).unwrap()
  assert_eq(active.latest_event_type, Some(@moonlineage.Other))
  assert_eq(active.latest_event_time, Some("2026-12-16T10:00:00Z"))
  assert_eq(active.lifecycle_state, @moonlineage.Active)
  assert_eq(active.active_runs, 1)

  let complete_after_other = @moonlineage.LineageGraph::new()
  ignore(
    complete_after_other.ingest([
      status_event("2026-12-16T10:05:00Z", @moonlineage.Other, run_id, job),
      status_event("2026-12-16T10:03:00Z", @moonlineage.Complete, run_id, job),
    ]),
  )
  let succeeded = complete_after_other.job_status(job).unwrap()
  assert_eq(succeeded.latest_event_type, Some(@moonlineage.Other))
  assert_eq(succeeded.lifecycle_state, @moonlineage.Succeeded)
  assert_eq(succeeded.active_runs, 0)
  let replayed = @moonlineage.replay_snapshot_json_text(
    complete_after_other.snapshot_json_text(),
  ).unwrap()
  let replayed_status = replayed.job_status(job).unwrap()
  assert_eq(replayed_status.latest_event_type, Some(@moonlineage.Other))
  assert_eq(replayed_status.lifecycle_state, @moonlineage.Succeeded)

  let stale_failure = @moonlineage.LineageGraph::new()
  ignore(
    stale_failure.ingest([
      status_event("2026-12-16T10:00:00Z", @moonlineage.Complete, run_id, job),
      status_event("2026-12-16T09:50:00Z", @moonlineage.Fail, run_id, job),
    ]),
  )
  assert_eq(
    stale_failure.job_status(job).unwrap().lifecycle_state,
    @moonlineage.Succeeded,
  )
}

///|
test "parsed JSON schema decoding matches the text entry point" {
  let fixtures = [
    (
      #|{"fields":[{"name":"payload","type":"STRUCT","fields":[{"name":"id","type":"LONG","nullable":false}]}]}
    ),
    (
      #|{"namespace":"s3","name":"curated/orders","facets":{"schema":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-2-0/SchemaDatasetFacet.json#/$defs/SchemaDatasetFacet","fields":[{"name":"id","type":"LONG"}]}}}
    ),
  ]
  for fixture in fixtures {
    let from_text = @moonlineage.decode_schema_text(fixture).unwrap()
    let from_json = @moonlineage.decode_schema_json(@json.parse(fixture)).unwrap()
    assert_eq(from_json, from_text)
  }
  let deleted =
    #|{"facets":{"schema":{"_deleted":true,"fields":[{"name":"stale","type":"LONG"}]}}}
  match @moonlineage.decode_schema_json(@json.parse(deleted)) {
    Ok(_) => fail("expected parsed deleted schema to fail")
    Err(message) => assert_true(message.contains("deleted schema facet"))
  }
}

///|
test "year zero leap day remains earlier than march first" {
  let job = @moonlineage.JobId::new("orders", "year_zero")
  let run_id = "96666666-6666-4666-8666-666666666666"
  let graph = @moonlineage.LineageGraph::new()
  ignore(
    graph.ingest([
      status_event("0000-03-01T12:00:00Z", @moonlineage.Running, run_id, job),
      status_event("0000-02-29T12:00:00Z", @moonlineage.Complete, run_id, job),
    ]),
  )
  let status = graph.job_status(job).unwrap()
  assert_eq(status.latest_event_type, Some(@moonlineage.Running))
  assert_eq(status.latest_event_time, Some("0000-03-01T12:00:00Z"))
  assert_eq(status.lifecycle_state, @moonlineage.Active)
}

///|
test "dataset and job accessors preserve namespace and name separately" {
  let dataset = @moonlineage.DatasetId::new("https://example.com/ns", "raw/a")
  assert_eq(dataset.namespace_id(), "https://example.com/ns")
  assert_eq(dataset.name(), "raw/a")
  let job = @moonlineage.JobId::new("orders", "clean/orders")
  assert_eq(job.namespace_id(), "orders")
  assert_eq(job.name(), "clean/orders")
}

///|
test "indexed job and run keys do not collide on delimiter-heavy identities" {
  let graph = @moonlineage.LineageGraph::new()
  let first_job = @moonlineage.JobId::new("a:b", "c")
  let second_job = @moonlineage.JobId::new("a", "b:c")
  let first = @moonlineage.LineageEvent::new(
    "2026-12-16T10:00:00Z",
    "https://example.com/producer",
    @moonlineage.Complete,
    "97777777-7777-4777-8777-777777777777",
    first_job,
    [],
    [],
  )
  let second = @moonlineage.LineageEvent::new(
    "2026-12-16T10:01:00Z",
    "https://example.com/producer",
    @moonlineage.Start,
    "97777777-7777-4777-8777-777777777778",
    second_job,
    [],
    [],
  )
  assert_eq(graph.ingest([first, second]), 2)
  assert_eq(graph.job_count(), 2)
  assert_eq(
    graph.job_status(first_job).unwrap().lifecycle_state,
    @moonlineage.Succeeded,
  )
  assert_eq(
    graph.job_status(second_job).unwrap().lifecycle_state,
    @moonlineage.Active,
  )
}

///|
test "late edges preserve job insertion order in indexed adjacency" {
  let graph = @moonlineage.LineageGraph::new()
  let x = @moonlineage.DatasetId::new("test", "x")
  let a = @moonlineage.DatasetId::new("test", "a")
  let b = @moonlineage.DatasetId::new("test", "b")
  let y = @moonlineage.DatasetId::new("test", "y")
  let first_job = @moonlineage.JobId::new("test", "first")
  let second_job = @moonlineage.JobId::new("test", "second")
  let first_initial = @moonlineage.LineageEvent::new(
    "2026-12-16T10:00:00Z",
    "https://example.com/producer",
    @moonlineage.Complete,
    "98888888-8888-4888-8888-888888888888",
    first_job,
    [@moonlineage.DatasetRef::new(x)],
    [@moonlineage.DatasetRef::new(a)],
  )
  let second = @moonlineage.LineageEvent::new(
    "2026-12-16T10:01:00Z",
    "https://example.com/producer",
    @moonlineage.Complete,
    "98999999-9999-4999-8999-999999999999",
    second_job,
    [@moonlineage.DatasetRef::new(b)],
    [@moonlineage.DatasetRef::new(y)],
  )
  let first_late_edge = @moonlineage.LineageEvent::new(
    "2026-12-16T10:02:00Z",
    "https://example.com/producer",
    @moonlineage.Complete,
    "99000000-0000-4000-8000-000000000000",
    first_job,
    [@moonlineage.DatasetRef::new(x)],
    [@moonlineage.DatasetRef::new(y)],
  )
  ignore(graph.ingest([first_initial, second, first_late_edge]))
  assert_eq(graph.direct_downstream_datasets(x), [a, y])
  assert_eq(graph.direct_upstream_datasets(y), [x, b])
  assert_eq(graph.upstream_datasets(y), [x, b])
}

///|
test "JSON nesting guard accepts the exact limit and rejects deeper input" {
  let open = StringBuilder()
  let close = StringBuilder()
  let mut index = 0
  while index < 256 {
    open.write_char('[')
    close.write_char(']')
    index += 1
  }
  let at_limit = open.to_string() + close.to_string()
  assert_eq(@moonlineage.validate_json_nesting(at_limit), Ok(()))

  let too_deep = "[" + at_limit + "]"
  match @moonlineage.validate_json_nesting(too_deep) {
    Ok(_) => fail("expected nesting limit rejection")
    Err(message) => assert_true(message.contains("256-level limit"))
  }
  let quoted = "\"[[[not nesting]]]\""
  assert_eq(@moonlineage.validate_json_nesting(quoted), Ok(()))
}

///|
test "column lineage rejects oversized SQL before tokenization" {
  let sql = StringBuilder()
  let mut index = 0
  while index <= @moonlineage.MAX_COLUMN_LINEAGE_SQL_BYTES {
    sql.write_char(' ')
    index += 1
  }
  match @moonlineage.parse_column_lineage_sql(sql.to_string()) {
    Ok(_) => fail("expected oversized SQL to fail")
    Err(message) => assert_true(message.contains("1048576-byte limit"))
  }
}

///|
test "column lineage accepts SQL at the exact UTF-8 byte limit" {
  let base = "SELECT order_id FROM orders"
  let sql = StringBuilder()
  sql.write(base)
  let mut index = base.length()
  while index < @moonlineage.MAX_COLUMN_LINEAGE_SQL_BYTES {
    sql.write_char(' ')
    index += 1
  }
  let report = @moonlineage.parse_column_lineage_sql(sql.to_string()).unwrap()
  assert_eq(report.outputs.length(), 1)
  assert_eq(report.outputs[0].output, "order_id")
}

///|
test "column lineage byte limit counts multibyte UTF-8 code points" {
  let sql = StringBuilder()
  let mut index = 0
  while index < 524_289 {
    sql.write_char('\u{0800}')
    index += 1
  }
  match @moonlineage.parse_column_lineage_sql(sql.to_string()) {
    Ok(_) => fail("expected multibyte SQL above 1 MiB to fail")
    Err(message) => assert_true(message.contains("1048576-byte limit"))
  }
}

///|
test "schema facet shorthand validates supplied metadata and deletion flags" {
  let invalid = [
    (
      #|{"fields":[{"name":"id","type":"LONG"}],"_deleted":true}
    ),
    (
      #|{"fields":[{"name":"id","type":"LONG"}],"_deleted":"yes"}
    ),
    (
      #|{"facets":{"schema":{"_producer":":","_schemaURL":"https://openlineage.io/spec/facets/1-2-0/SchemaDatasetFacet.json#/$defs/SchemaDatasetFacet","fields":[]}}}
    ),
    (
      #|{"facets":{"schema":{"_producer":"https://example.com/producer","_schemaURL":"https://example.com/schema","fields":[]}}}
    ),
  ]
  for source in invalid {
    match @moonlineage.decode_schema_text(source) {
      Ok(_) => fail("expected invalid schema facet metadata to fail")
      Err(message) =>
        assert_true(
          message.contains("deleted schema facet") ||
          message.contains("_deleted") ||
          message.contains("_producer") ||
          message.contains("unsupported SchemaDatasetFacet"),
        )
    }
  }
  let valid =
    #|{"facets":{"schema":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-2-0/SchemaDatasetFacet.json#/$defs/SchemaDatasetFacet","fields":[{"name":"id","type":"LONG"}]}}}
  assert_eq(@moonlineage.decode_schema_text(valid).unwrap().length(), 1)
}

///|
test "public event constructors detach mutable arrays and facet JSON" {
  let producer = "https://example.com/producer"
  let input_id = @moonlineage.DatasetId::new("check", "input")
  let schema = [@moonlineage.SchemaField::new("id", "LONG", false)]
  let input = @moonlineage.DatasetRef::with_schema(input_id, schema)
  let inputs = [input]
  let nested : Map[String, Json] = Map([])
  nested.set("value", Json::string("before"))
  let custom : Map[String, Json] = Map([])
  custom.set("_producer", Json::string(producer))
  custom.set("_schemaURL", Json::string("https://example.com/facet"))
  custom.set("payload", Json::object(nested))
  let run_facets : Map[String, Json] = Map([])
  run_facets.set("custom", Json::object(custom))
  let job_facets : Map[String, Json] = Map([])
  let event = @moonlineage.LineageEvent::with_facets(
    "2026-12-18T10:00:00Z",
    producer,
    @moonlineage.RUN_EVENT_SCHEMA_URL,
    @moonlineage.Complete,
    "11111111-1111-4111-8111-111111111111",
    @moonlineage.JobId::new("check", "copy"),
    run_facets,
    job_facets,
    inputs,
    [],
  )
  let graph = @moonlineage.LineageGraph::new()
  ignore(graph.ingest([event]))

  inputs.clear()
  schema.clear()
  nested.set("value", Json::string("after-original"))
  custom.set("payload", Json::string("after-direct"))
  run_facets.clear()
  job_facets.set("unexpected", Json::string("after-job-mutation"))

  let snapshot_before = graph.snapshot_json_text()
  assert_true(snapshot_before.contains("\"before\""))
  assert_false(snapshot_before.contains("after-original"))
  assert_false(snapshot_before.contains("after-direct"))
  assert_false(snapshot_before.contains("after-job-mutation"))
  match @json.parse(snapshot_before) {
    Object(root) =>
      match root.get("events") {
        Some(Array(events)) =>
          match events[0] {
            Object(snapshot_event) =>
              match snapshot_event.get("inputs") {
                Some(Array(values)) => assert_eq(values.length(), 1)
                _ =>
                  fail("snapshot inputs were cleared through caller mutation")
              }
            _ => fail("snapshot event must be an object")
          }
        _ => fail("snapshot events are missing")
      }
    _ => fail("snapshot must be an object")
  }

  let encoded = @moonlineage.encode_run_event(event)
  match encoded {
    Object(root) =>
      match root.get("run") {
        Some(Object(run)) =>
          match run.get("facets") {
            Some(Object(facets)) =>
              match facets.get("custom") {
                Some(Object(payload)) =>
                  payload.set("payload", Json::string("after-encoded-mutation"))
                _ => fail("encoded run facet is missing")
              }
            _ => fail("encoded run facets are missing")
          }
        _ => fail("encoded run object is missing")
      }
    _ => fail("encoded event must be an object")
  }
  assert_eq(graph.snapshot_json_text(), snapshot_before)
}

///|
test "parsed JSON decoders detach caller-owned facet and extension maps" {
  let source =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-18T10:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"11111111-1111-4111-8111-111111111111","facets":{"custom":{"_producer":"https://example.com/producer","_schemaURL":"https://example.com/facet","payload":{"value":"before"}}}},"job":{"namespace":"check","name":"decode"},"x-extension":{"owner":"before"}}
  let parsed = @json.parse(source)
  let event = @moonlineage.decode_run_event(parsed).unwrap()
  match parsed {
    Object(root) => {
      match root.get("run") {
        Some(Object(run)) =>
          match run.get("facets") {
            Some(Object(facets)) =>
              match facets.get("custom") {
                Some(Object(custom)) =>
                  custom.set("payload", Json::string("after"))
                _ => fail("source run facet is missing")
              }
            _ => fail("source run facets are missing")
          }
        _ => fail("source run object is missing")
      }
      match root.get("x-extension") {
        Some(Object(extension)) => extension.set("owner", Json::string("after"))
        _ => fail("source extension is missing")
      }
    }
    _ => fail("source JSON must be an object")
  }
  let encoded = @moonlineage.encode_run_event(event).stringify()
  assert_true(encoded.contains("\"before\""))
  assert_false(encoded.contains("\"after\""))

  let dataset_source =
    #|{"namespace":"check","name":"parsed","facets":{"custom":{"_producer":"https://example.com/producer","_schemaURL":"https://example.com/facet","payload":{"value":"before-dataset"}}},"x-dataset":{"owner":"before-dataset"}}
  let dataset_parsed = @json.parse(dataset_source)
  let dataset = @moonlineage.decode_dataset(dataset_parsed, "$").unwrap()
  match dataset_parsed {
    Object(root) => {
      match root.get("facets") {
        Some(Object(facets)) =>
          match facets.get("custom") {
            Some(Object(custom)) =>
              custom.set("payload", Json::string("after-dataset"))
            _ => fail("source dataset facet is missing")
          }
        _ => fail("source dataset facets are missing")
      }
      match root.get("x-dataset") {
        Some(Object(extension)) =>
          extension.set("owner", Json::string("after-dataset"))
        _ => fail("source dataset extension is missing")
      }
    }
    _ => fail("source dataset must be an object")
  }
  let encoded_dataset = @moonlineage.encode_dataset(
    dataset, "https://example.com/producer",
  ).stringify()
  assert_true(encoded_dataset.contains("before-dataset"))
  assert_false(encoded_dataset.contains("after-dataset"))

  let job_source =
    #|{"eventTime":"2026-12-18T10:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent","job":{"namespace":"check","name":"parsed","facets":{"custom":{"_producer":"https://example.com/producer","_schemaURL":"https://example.com/facet","payload":{"value":"before-job"}}},"x-job":{"owner":"before-job"}}}
  let job_parsed = @json.parse(job_source)
  let job_event = @moonlineage.decode_job_event(job_parsed).unwrap()
  match job_parsed {
    Object(root) =>
      match root.get("job") {
        Some(Object(job)) => {
          match job.get("facets") {
            Some(Object(facets)) =>
              match facets.get("custom") {
                Some(Object(custom)) =>
                  custom.set("payload", Json::string("after-job"))
                _ => fail("source job facet is missing")
              }
            _ => fail("source job facets are missing")
          }
          match job.get("x-job") {
            Some(Object(extension)) =>
              extension.set("owner", Json::string("after-job"))
            _ => fail("source job extension is missing")
          }
        }
        _ => fail("source job object is missing")
      }
    _ => fail("source job event must be an object")
  }
  let encoded_job = @moonlineage.encode_job_event(job_event).stringify()
  assert_true(encoded_job.contains("before-job"))
  assert_false(encoded_job.contains("after-job"))
}

///|
test "snapshot text preserves a maximum-depth accepted event" {
  let nested = StringBuilder()
  let mut index = 0
  while index < 255 {
    nested.write_char('[')
    index += 1
  }
  nested.write_char('0')
  index = 0
  while index < 255 {
    nested.write_char(']')
    index += 1
  }
  let source = "{\"eventType\":\"COMPLETE\",\"eventTime\":\"2026-12-18T10:00:00Z\",\"producer\":\"https://example.com/producer\",\"schemaURL\":\"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent\",\"run\":{\"runId\":\"11111111-1111-4111-8111-111111111111\"},\"job\":{\"namespace\":\"check\",\"name\":\"depth\"},\"x-deep\":" +
    nested.to_string() +
    "}"
  let event = @moonlineage.decode_openlineage_event_text(source).unwrap()
  let graph = @moonlineage.LineageGraph::new()
  graph.apply_openlineage_event(event)
  let snapshot = graph.snapshot_json_text()
  let replayed = @moonlineage.replay_snapshot_json_text(snapshot).unwrap()
  assert_eq(replayed.loaded_event_count(), 1)
  assert_eq(replayed.snapshot_json_text(), snapshot)

  let too_deep = StringBuilder()
  index = 0
  while index < 259 {
    too_deep.write_char('[')
    index += 1
  }
  index = 0
  while index < 259 {
    too_deep.write_char(']')
    index += 1
  }
  match @moonlineage.validate_snapshot_json_nesting(too_deep.to_string()) {
    Ok(_) => fail("expected snapshot envelope limit rejection")
    Err(message) => assert_true(message.contains("258-level limit"))
  }
}

///|
test "snapshot text is compact and preserves numeric literal spellings" {
  let source =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-18T10:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"11111111-1111-4111-8111-111111111111"},"job":{"namespace":"check","name":"numbers"},"x":[1e9,1e20,1.00e+0]}
  let event = @moonlineage.decode_openlineage_event_text(source).unwrap()
  assert_true(
    @moonlineage.encode_openlineage_event_text(event).contains(
      "[1e9,1e20,1.00e+0]",
    ),
  )
  let graph = @moonlineage.LineageGraph::new()
  graph.apply_openlineage_event(event)
  let snapshot = graph.snapshot_json_text()
  assert_eq(snapshot, graph.snapshot_json().stringify())
  assert_true(snapshot.contains("[1e9,1e20,1.00e+0]"))
  assert_false(snapshot.contains("\n"))
  let replayed = @moonlineage.replay_snapshot_json_text(snapshot).unwrap()
  assert_eq(replayed.snapshot_json_text(), snapshot)
}
