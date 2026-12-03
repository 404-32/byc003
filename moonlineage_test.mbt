///|
fn sample_event() -> @moonlineage.LineageEvent {
  @moonlineage.LineageEvent::new(
    "2026-12-03T08:00:00Z",
    "https://github.com/404-32/byc003",
    @moonlineage.Complete,
    "run-clean-001",
    @moonlineage.JobId::new("pipeline", "clean"),
    [
      @moonlineage.DatasetRef::new(
        @moonlineage.DatasetId::new("s3", "raw/orders"),
      ),
    ],
    [
      @moonlineage.DatasetRef::with_schema(
        @moonlineage.DatasetId::new("s3", "curated/orders"),
        [
          @moonlineage.SchemaField::new("id", "LONG", false),
          @moonlineage.SchemaField::new("amount", "DECIMAL", false),
        ],
      ),
    ],
  )
}

///|
test "incremental graph and impact traversal" {
  let graph = @moonlineage.LineageGraph::new()
  let clean = sample_event()
  let train = @moonlineage.LineageEvent::new(
    "2026-12-03T09:00:00Z",
    "https://github.com/404-32/byc003",
    @moonlineage.Complete,
    "run-train-001",
    @moonlineage.JobId::new("ml", "train"),
    [
      @moonlineage.DatasetRef::new(
        @moonlineage.DatasetId::new("s3", "curated/orders"),
      ),
    ],
    [
      @moonlineage.DatasetRef::new(
        @moonlineage.DatasetId::new("ml", "model-v1"),
      ),
    ],
  )
  assert_eq(graph.ingest([clean, train]), 2)
  assert_eq(graph.ingest([clean]), 0)
  let downstream = graph.downstream_datasets(
    @moonlineage.DatasetId::new("s3", "raw/orders"),
  )
  assert_eq(downstream, [
    @moonlineage.DatasetId::new("s3", "curated/orders"),
    @moonlineage.DatasetId::new("ml", "model-v1"),
  ])
  assert_eq(
    graph.impacted_jobs(@moonlineage.DatasetId::new("s3", "raw/orders")),
    [
      @moonlineage.JobId::new("pipeline", "clean"),
      @moonlineage.JobId::new("ml", "train"),
    ],
  )
}

///|
test "schema diff reports breaking changes" {
  let changes = @moonlineage.diff_schema(
    [
      @moonlineage.SchemaField::new("id", "LONG", false),
      @moonlineage.SchemaField::new("amount", "DECIMAL", false),
    ],
    [
      @moonlineage.SchemaField::new("id", "STRING", false),
      @moonlineage.SchemaField::new("currency", "STRING", false),
    ],
  )
  assert_eq(changes.length(), 3)
  assert_eq(changes[0], @moonlineage.TypeChanged("id", "LONG", "STRING"))
  assert_eq(changes[1], @moonlineage.Removed("amount", "DECIMAL"))
  assert_eq(changes[2], @moonlineage.Added("currency", "STRING"))
}

///|
test "OpenLineage JSON round trip" {
  let event = sample_event()
  let text = @moonlineage.encode_run_event_text(event)
  match @moonlineage.decode_run_event_text(text) {
    Ok(decoded) => assert_eq(decoded, event)
    Err(message) => fail(message)
  }
}

///|
test "decode validates required fields" {
  let invalid =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-03T08:00:00Z","producer":"test","run":{"runId":"r1"},"job":{"namespace":"jobs","name":"a"},"inputs":[]}
  match @moonlineage.decode_run_event_text(invalid) {
    Ok(_) => fail("expected a decode error")
    Err(message) => assert_true(message.contains("outputs"))
  }
}

///|
test "traversal terminates on a cycle" {
  let graph = @moonlineage.LineageGraph::new()
  let a = @moonlineage.DatasetId::new("test", "a")
  let b = @moonlineage.DatasetId::new("test", "b")
  let forward = @moonlineage.LineageEvent::new(
    "2026-12-03T10:00:00Z",
    "test",
    @moonlineage.Complete,
    "cycle-1",
    @moonlineage.JobId::new("test", "forward"),
    [@moonlineage.DatasetRef::new(a)],
    [@moonlineage.DatasetRef::new(b)],
  )
  let backward = @moonlineage.LineageEvent::new(
    "2026-12-03T10:01:00Z",
    "test",
    @moonlineage.Complete,
    "cycle-2",
    @moonlineage.JobId::new("test", "backward"),
    [@moonlineage.DatasetRef::new(b)],
    [@moonlineage.DatasetRef::new(a)],
  )
  ignore(graph.ingest([forward, backward]))
  assert_eq(graph.downstream_datasets(a), [b])
  assert_eq(graph.upstream_datasets(a), [b])
}

///|
test "dataset schema facet is decoded and encoded" {
  let source =
    #|{"namespace":"s3","name":"curated/orders","facets":{"schema":{"fields":[{"name":"id","type":"LONG","nullable":false},{"name":"note","type":"STRING","nullable":true}]}}}
  let dataset = @moonlineage.decode_dataset(@json.parse(source), "$")
  let decoded = match dataset {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  assert_eq(decoded.schema.length(), 2)
  assert_eq(decoded.schema[0].name, "id")
  assert_eq(decoded.schema[1].nullable, true)
  let encoded = @moonlineage.encode_dataset(decoded)
  assert_true(encoded is Object(_))
  assert_true(encoded.stringify().contains("\"facets\""))
}

///|
test "duplicate JSON keys are rejected" {
  let duplicate =
    #|{"eventType":"START","eventType":"COMPLETE","eventTime":"2026-12-03T08:00:00Z","producer":"test","run":{"runId":"r1"},"job":{"namespace":"jobs","name":"a"},"inputs":[],"outputs":[]}
  match @moonlineage.decode_run_event_text(duplicate) {
    Ok(_) => fail("expected duplicate-key parsing to fail")
    Err(message) => assert_true(message.contains("invalid JSON"))
  }
}
