///|
fn nested_json_arrays(depth : Int32) -> Json {
  let mut value = Json::null()
  let mut index = 0
  while index < depth {
    value = Json::array([value])
    index += 1
  }
  value
}

///|
fn json_with_extra(source : String, key : String, value : Json) -> Json {
  let parsed = @json.parse(source) catch { _ => Json::null() }
  match parsed {
    Object(object) => {
      object.set(key, value)
      Json::object(object)
    }
    _ => Json::null()
  }
}

///|
test "programmatic JSON decoders enforce iterative nesting bounds" {
  let run_source =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-22T10:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"12121212-1212-4212-8212-121212121212"},"job":{"namespace":"nest","name":"run"}}
  let run_at_limit = json_with_extra(
    run_source,
    "x-deep",
    nested_json_arrays(255),
  )
  assert_true(@moonlineage.decode_run_event(run_at_limit) is Ok(_))
  assert_true(@moonlineage.decode_openlineage_event(run_at_limit) is Ok(_))
  let run_over = json_with_extra(run_source, "x-deep", nested_json_arrays(256))
  match @moonlineage.decode_run_event(run_over) {
    Ok(_) => fail("expected 257-level run event JSON to fail")
    Err(message) => assert_true(message.contains("256-level limit"))
  }
  match @moonlineage.decode_openlineage_event(run_over) {
    Ok(_) => fail("expected 257-level dispatched event JSON to fail")
    Err(message) => assert_true(message.contains("256-level limit"))
  }

  let dataset_source =
    #|{"eventTime":"2026-12-22T10:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/DatasetEvent","dataset":{"namespace":"nest","name":"dataset"}}
  let dataset_over = json_with_extra(
    dataset_source,
    "x-deep",
    nested_json_arrays(256),
  )
  match @moonlineage.decode_dataset_event(dataset_over) {
    Ok(_) => fail("expected deeply nested DatasetEvent JSON to fail")
    Err(message) => assert_true(message.contains("256-level limit"))
  }

  let job_source =
    #|{"eventTime":"2026-12-22T10:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent","job":{"namespace":"nest","name":"job"}}
  let job_over = json_with_extra(job_source, "x-deep", nested_json_arrays(256))
  match @moonlineage.decode_job_event(job_over) {
    Ok(_) => fail("expected deeply nested JobEvent JSON to fail")
    Err(message) => assert_true(message.contains("256-level limit"))
  }

  match @moonlineage.decode_schema_json(nested_json_arrays(257)) {
    Ok(_) => fail("expected deeply nested schema JSON to fail")
    Err(message) => assert_true(message.contains("256-level limit"))
  }

  let snapshot_at_limit = Json::object({
    "schema": Json::string(@moonlineage.SNAPSHOT_SCHEMA),
    "openlineageSpecVersion": Json::string(
      @moonlineage.OPENLINEAGE_SPEC_VERSION,
    ),
    "events": Json::array([
      json_with_extra(run_source, "x-deep", nested_json_arrays(255)),
    ]),
  })
  assert_true(@moonlineage.replay_snapshot_json(snapshot_at_limit) is Ok(_))
  let snapshot_over = Json::object({
    "schema": Json::string(@moonlineage.SNAPSHOT_SCHEMA),
    "openlineageSpecVersion": Json::string(
      @moonlineage.OPENLINEAGE_SPEC_VERSION,
    ),
    "events": Json::array([
      json_with_extra(run_source, "x-deep", nested_json_arrays(256)),
    ]),
  })
  match @moonlineage.replay_snapshot_json(snapshot_over) {
    Ok(_) => fail("expected deeply nested snapshot JSON to fail")
    Err(message) => assert_true(message.contains("258-level limit"))
  }
}

///|
test "python consumer time compatibility rejects only year zero and leap seconds" {
  assert_true(
    @moonlineage.validate_openlineage_python_time(
      "2026-12-22T10:00:00.1234567890+23:59",
    )
    is Ok(_),
  )
  match @moonlineage.validate_openlineage_python_time("0000-02-29T10:00:00Z") {
    Ok(_) => fail("year 0000 must be incompatible with the Python consumer")
    Err(message) => assert_true(message.contains("year 0000"))
  }
  match @moonlineage.validate_openlineage_python_time("2016-12-31T23:59:60Z") {
    Ok(_) => fail("leap second must be incompatible with the Python consumer")
    Err(message) => assert_true(message.contains("leap second"))
  }
  match @moonlineage.validate_openlineage_python_time("not-a-time") {
    Ok(_) => fail("malformed time must be rejected")
    Err(message) => assert_true(message.contains("RFC 3339"))
  }
}

///|
test "programmatic deeply nested facets clone iteratively" {
  let mut deep = Json::number(7.0)
  let mut index = 0
  while index < 12_000 {
    if index % 2 == 0 {
      deep = Json::array([deep])
    } else {
      let node : Map[String, Json] = Map([])
      node.set("n", deep)
      deep = Json::object(node)
    }
    index += 1
  }
  let facets : Map[String, Json] = Map([])
  facets.set("deep", deep)
  let event = @moonlineage.LineageEvent::with_facets(
    "2026-12-23T22:00:00Z",
    "https://example.com/producer",
    @moonlineage.RUN_EVENT_SCHEMA_URL,
    @moonlineage.Start,
    "dddddddd-dddd-4ddd-8ddd-dddddddddddd",
    @moonlineage.JobId::new("audit", "deep-programmatic"),
    facets,
    Map([]),
    [],
    [],
  )
  let encoded = @moonlineage.encode_run_event(event)
  let cloned = match encoded {
    Object(root) =>
      match root.get("run") {
        Some(Object(run)) =>
          match run.get("facets") {
            Some(Object(run_facets)) => run_facets.get("deep")
            _ => None
          }
        _ => None
      }
    _ => None
  }
  let mut current = match cloned {
    Some(value) => value
    None => fail("encoded run facets are missing")
  }
  let mut levels = 0
  while true {
    match current {
      Array(values) => {
        assert_eq(values.length(), 1)
        current = values[0]
        levels += 1
      }
      Object(values) =>
        match values.get("n") {
          Some(value) => {
            current = value
            levels += 1
          }
          None => fail("nested object lost its payload")
        }
      Number(_, ..) => break
      _ => fail("deeply nested facet leaf changed type")
    }
  }
  assert_eq(levels, 12_000)
  let text = @moonlineage.encode_run_event_text(event)
  assert_true(text.has_prefix("{\"eventType\":\"START\""))
  assert_true(text.has_suffix("}"))
  let graph = @moonlineage.LineageGraph::new()
  assert_false(graph.apply(event))
  assert_eq(graph.loaded_event_count(), 0)
}

///|
fn event_with_run_facet_depth(depth : Int32) -> @moonlineage.LineageEvent {
  let mut value = Json::null()
  let mut index = 0
  while index < depth {
    value = Json::array([value])
    index += 1
  }
  let facets : Map[String, Json] = Map([])
  let payload : Map[String, Json] = Map([])
  payload.set("_producer", Json::string("https://example.com/producer"))
  payload.set("_schemaURL", Json::string("https://example.com/facet"))
  payload.set("payload", value)
  facets.set("deep", Json::object(payload))
  @moonlineage.LineageEvent::with_facets(
    "2026-12-23T22:01:00Z",
    "https://example.com/producer",
    @moonlineage.RUN_EVENT_SCHEMA_URL,
    @moonlineage.Start,
    "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee",
    @moonlineage.JobId::new("audit", "facet-boundary"),
    facets,
    Map([]),
    [],
    [],
  )
}

///|
test "programmatic graph ingestion enforces exact encoded facet depth" {
  let accepted = event_with_run_facet_depth(252)
  let accepted_graph = @moonlineage.LineageGraph::new()
  assert_true(accepted_graph.apply(accepted))
  assert_eq(accepted_graph.loaded_event_count(), 1)
  let accepted_snapshot = accepted_graph.snapshot_json()
  assert_eq(accepted_graph.snapshot_json_text(), accepted_snapshot.stringify())
  let replayed = @moonlineage.replay_snapshot_json_text(
    accepted_graph.snapshot_json_text(),
  ).unwrap()
  assert_eq(replayed.loaded_event_count(), 1)
  let rejected = event_with_run_facet_depth(253)
  let rejected_graph = @moonlineage.LineageGraph::new()
  assert_false(rejected_graph.apply(rejected))
  assert_eq(rejected_graph.loaded_event_count(), 0)
}

///|
fn deep_schema_field(
  depth : Int32,
  leaf_type : String,
) -> @moonlineage.SchemaField {
  let mut field = @moonlineage.SchemaField::new("leaf", leaf_type, false)
  let mut index = 0
  while index < depth {
    let parent = @moonlineage.SchemaField::new("node", "STRUCT", false)
    parent.children.push(field)
    field = parent
    index += 1
  }
  field
}

///|
test "programmatic deep schema fields encode and diff iteratively" {
  let left = deep_schema_field(3_000, "LONG")
  let right = deep_schema_field(3_000, "DECIMAL")
  let dataset = @moonlineage.DatasetRef::with_schema(
    @moonlineage.DatasetId::new("audit", "deep-schema"),
    [left],
  )
  let event = @moonlineage.LineageEvent::new(
    "2026-12-23T22:02:00Z",
    "https://example.com/producer",
    @moonlineage.Complete,
    "ffffffff-ffff-4fff-8fff-ffffffffffff",
    @moonlineage.JobId::new("audit", "deep-schema"),
    [],
    [dataset],
  )
  let encoded = @moonlineage.encode_run_event(event)
  let mut encoded_fields = match encoded {
    Object(root) =>
      match root.get("outputs") {
        Some(Array(outputs)) =>
          match outputs[0] {
            Object(output) =>
              match output.get("facets") {
                Some(Object(facets)) =>
                  match facets.get("schema") {
                    Some(Object(schema)) =>
                      match schema.get("fields") {
                        Some(Array(fields)) => fields
                        _ => []
                      }
                    _ => []
                  }
                _ => []
              }
            _ => []
          }
        _ => []
      }
    _ => []
  }
  let mut encoded_levels = 0
  while true {
    assert_eq(encoded_fields.length(), 1)
    match encoded_fields[0] {
      Object(field) => {
        encoded_levels += 1
        match field.get("name") {
          Some(String(name)) =>
            if name == "leaf" {
              match field.get("type") {
                Some(String(value)) => assert_eq(value, "LONG")
                _ => fail("encoded leaf field lost its type")
              }
              break
            }
          _ => ()
        }
        encoded_fields = match field.get("fields") {
          Some(Array(children)) => children
          _ => fail("encoded nested schema field lost its children")
        }
      }
      _ => fail("encoded nested schema field is not an object")
    }
  }
  assert_eq(encoded_levels, 3_001)
  let changes = @moonlineage.diff_schema([left], [right])
  assert_eq(changes.length(), 1)
  match changes[0] {
    @moonlineage.TypeChanged(path, before, after) => {
      assert_true(path.has_prefix("node.node."))
      assert_true(path.has_suffix(".leaf"))
      assert_eq(before, "LONG")
      assert_eq(after, "DECIMAL")
    }
    _ => fail("deep schema type change was not reported")
  }
}

///|
fn event_with_schema_depth(depth : Int32) -> @moonlineage.LineageEvent {
  let dataset = @moonlineage.DatasetRef::with_schema(
    @moonlineage.DatasetId::new("audit", "schema-depth"),
    [deep_schema_field(depth, "LONG")],
  )
  @moonlineage.LineageEvent::new(
    "2026-12-23T22:03:00Z",
    "https://example.com/producer",
    @moonlineage.Complete,
    "12121212-1212-4121-8121-121212121212",
    @moonlineage.JobId::new("audit", "schema-depth"),
    [],
    [dataset],
  )
}

///|
test "programmatic schema field ingestion enforces exact encoded depth" {
  let accepted_graph = @moonlineage.LineageGraph::new()
  assert_true(accepted_graph.apply(event_with_schema_depth(124)))
  assert_eq(accepted_graph.loaded_event_count(), 1)
  let rejected_graph = @moonlineage.LineageGraph::new()
  assert_false(rejected_graph.apply(event_with_schema_depth(125)))
  assert_eq(rejected_graph.loaded_event_count(), 0)
}

///|
test "programmatic graph ingestion rejects invalid event timestamps" {
  let event = @moonlineage.LineageEvent::new(
    "not-an-rfc3339-time",
    "https://example.com/producer",
    @moonlineage.Start,
    "34343434-3434-4343-8343-343434343434",
    @moonlineage.JobId::new("audit", "invalid-time"),
    [],
    [],
  )
  let graph = @moonlineage.LineageGraph::new()
  assert_false(graph.apply(event))
  assert_eq(graph.loaded_event_count(), 0)
  assert_eq(graph.event_count(), 0)
  assert_eq(graph.job_count(), 0)
}

///|
test "programmatic graph ingestion rejects non-replayable metadata" {
  let invalid_producer = @moonlineage.LineageEvent::new(
    "2026-12-23T22:04:00Z",
    "not-a-uri",
    @moonlineage.Start,
    "45454545-4545-4545-8545-454545454545",
    @moonlineage.JobId::new("audit", "invalid-producer"),
    [],
    [],
  )
  let graph = @moonlineage.LineageGraph::new()
  assert_false(graph.apply(invalid_producer))
  assert_eq(graph.loaded_event_count(), 0)
}

///|
test "programmatic non-finite JSON numbers are rejected" {
  let facets : Map[String, Json] = Map([])
  let facet : Map[String, Json] = Map([])
  facet.set("_producer", Json::string("https://example.com/producer"))
  facet.set("_schemaURL", Json::string("https://example.com/facet"))
  facet.set("payload", Json::number(@double.infinity))
  facets.set("non_finite", Json::object(facet))
  let event = @moonlineage.LineageEvent::with_facets(
    "2026-12-23T22:05:00Z",
    "https://example.com/producer",
    @moonlineage.RUN_EVENT_SCHEMA_URL,
    @moonlineage.Start,
    "56565656-5656-4565-8565-565656565656",
    @moonlineage.JobId::new("audit", "non-finite"),
    facets,
    Map([]),
    [],
    [],
  )
  let graph = @moonlineage.LineageGraph::new()
  assert_false(graph.apply(event))
  assert_eq(graph.loaded_event_count(), 0)
  match @moonlineage.decode_run_event(@moonlineage.encode_run_event(event)) {
    Ok(_) => fail("non-finite programmatic JSON must not decode")
    Err(message) => assert_true(message.contains("must be finite"))
  }
}

///|
test "programmatic preserved number representations must be valid JSON" {
  let make_event = fn(repr : String) -> @moonlineage.LineageEvent {
    let facets : Map[String, Json] = Map([])
    let facet : Map[String, Json] = Map([])
    facet.set("_producer", Json::string("https://example.com/producer"))
    facet.set("_schemaURL", Json::string("https://example.com/facet"))
    facet.set("payload", Json::number(1.0, repr~))
    facets.set("custom", Json::object(facet))
    @moonlineage.LineageEvent::with_facets(
      "2026-12-23T22:06:00Z",
      "https://example.com/producer",
      @moonlineage.RUN_EVENT_SCHEMA_URL,
      @moonlineage.Start,
      "57575757-5757-4575-8575-575757575757",
      @moonlineage.JobId::new("audit", "number-repr"),
      facets,
      Map([]),
      [],
      [],
    )
  }
  for invalid in ["NaN", "", "01", "1.", "1e", "1e+", "0x10", " 1"] {
    let event = make_event(invalid)
    match @moonlineage.decode_run_event(@moonlineage.encode_run_event(event)) {
      Ok(_) => fail("invalid preserved number repr must not decode: \{invalid}")
      Err(message) =>
        assert_true(message.contains("JSON number representation"))
    }
    let graph = @moonlineage.LineageGraph::new()
    assert_false(graph.apply(event))
    assert_eq(graph.loaded_event_count(), 0)
  }
  let valid = make_event("1e400")
  let graph = @moonlineage.LineageGraph::new()
  assert_true(graph.apply(valid))
  let snapshot = graph.snapshot_json_text()
  assert_true(snapshot.contains("\"payload\":1e400"))
  assert_true(@moonlineage.replay_snapshot_json_text(snapshot) is Ok(_))
}
