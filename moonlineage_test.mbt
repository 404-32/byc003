///|
fn sample_event() -> @moonlineage.LineageEvent {
  @moonlineage.LineageEvent::new(
    "2026-12-03T08:00:00Z",
    "https://github.com/404-32/byc003",
    @moonlineage.Complete,
    "11111111-1111-4111-8111-111111111111",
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
    "33333333-3333-4333-8333-333333333333",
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
    Ok(decoded) => {
      let second = @moonlineage.encode_run_event_text(decoded)
      match @moonlineage.decode_run_event_text(second) {
        Ok(decoded_again) => assert_eq(decoded_again, decoded)
        Err(message) => fail(message)
      }
    }
    Err(message) => fail(message)
  }
}

///|
test "decode validates required fields" {
  let invalid =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-03T08:00:00Z","producer":"https://example.com/producer","run":{"runId":"11111111-1111-4111-8111-111111111111"},"job":{"namespace":"jobs","name":"a"},"inputs":[]}
  match @moonlineage.decode_run_event_text(invalid) {
    Ok(_) => fail("expected a decode error")
    Err(message) => assert_true(message.contains("schemaURL"))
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
    "44444444-4444-4444-8444-444444444444",
    @moonlineage.JobId::new("test", "forward"),
    [@moonlineage.DatasetRef::new(a)],
    [@moonlineage.DatasetRef::new(b)],
  )
  let backward = @moonlineage.LineageEvent::new(
    "2026-12-03T10:01:00Z",
    "test",
    @moonlineage.Complete,
    "55555555-5555-4555-8555-555555555555",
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
    #|{"namespace":"s3","name":"curated/orders","facets":{"schema":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-2-0/SchemaDatasetFacet.json#/$defs/SchemaDatasetFacet","fields":[{"name":"id","type":"LONG","nullable":false},{"name":"note","type":"STRING","nullable":true}]}}}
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
  let encoded = @moonlineage.encode_dataset(
    decoded, "https://example.com/producer",
  )
  assert_true(encoded is Object(_))
  assert_true(encoded.stringify().contains("\"facets\""))
}

///|
test "duplicate JSON keys are rejected" {
  let duplicate =
    #|{"eventType":"START","eventType":"COMPLETE","eventTime":"2026-12-03T08:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"11111111-1111-4111-8111-111111111111"},"job":{"namespace":"jobs","name":"a"},"inputs":[],"outputs":[]}
  match @moonlineage.decode_run_event_text(duplicate) {
    Ok(_) => fail("expected duplicate-key parsing to fail")
    Err(message) => assert_true(message.contains("invalid JSON"))
  }
}

///|
test "all RunEvent facet containers and extensions survive round trip" {
  let source =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-03T11:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","facets":{"nominalTime":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-0-0/NominalTimeRunFacet.json","nominalStartTime":"2026-12-03T10:00:00Z"}}},"job":{"namespace":"jobs","name":"clean","facets":{"documentation":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-0-0/DocumentationJobFacet.json","description":"cleans orders"}}},"inputs":[{"namespace":"s3","name":"raw/orders","facets":{},"inputFacets":{"dataQualityMetrics":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-0-3/DataQualityMetricsInputDatasetFacet.json","rowCount":1,"columnMetrics":{}}}}],"outputs":[{"namespace":"s3","name":"curated/orders","facets":{"schema":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-2-0/SchemaDatasetFacet.json#/$defs/SchemaDatasetFacet","fields":[{"name":"id","type":"LONG","nullable":false,"description":"order id","ordinal_position":1,"fields":[{"name":"part","type":"STRING"}]}]}},"outputFacets":{"outputStatistics":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-0-1/OutputStatisticsOutputDatasetFacet.json","rowCount":2}},"x-custom":"preserved"}],"x-extension":{"version":1}}
  let event = match @moonlineage.decode_run_event_text(source) {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  let encoded = @moonlineage.encode_run_event_text(event)
  assert_eq(@json.parse(encoded), @json.parse(source))
}

///|
test "schema facets require producer and schema URL metadata" {
  let source =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-03T11:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"},"job":{"namespace":"jobs","name":"clean"},"outputs":[{"namespace":"s3","name":"curated/orders","facets":{"schema":{"fields":[{"name":"id"}]}}}]}
  match @moonlineage.decode_run_event_text(source) {
    Ok(_) => fail("expected missing facet metadata to fail")
    Err(message) => assert_true(message.contains("_producer"))
  }
}

///|
test "optional RunEvent fields keep their original presence" {
  let source =
    #|{"eventType":"RUNNING","eventTime":"2026-12-03T12:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"cccccccc-cccc-4ccc-8ccc-cccccccccccc"},"job":{"namespace":"jobs","name":"clean"}}
  let event = match @moonlineage.decode_run_event_text(source) {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  let encoded = @moonlineage.encode_run_event_text(event)
  assert_eq(@json.parse(encoded), @json.parse(source))
}
