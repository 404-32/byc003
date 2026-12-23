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
  assert_eq(text, @moonlineage.encode_run_event(event).stringify())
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
    "https://example.com/producer",
    @moonlineage.Complete,
    "44444444-4444-4444-8444-444444444444",
    @moonlineage.JobId::new("test", "forward"),
    [@moonlineage.DatasetRef::new(a)],
    [@moonlineage.DatasetRef::new(b)],
  )
  let backward = @moonlineage.LineageEvent::new(
    "2026-12-03T10:01:00Z",
    "https://example.com/producer",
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
test "impact does not report an unrelated producer of a downstream dataset" {
  let graph = @moonlineage.LineageGraph::new()
  let x = @moonlineage.DatasetId::new("test", "x")
  let y = @moonlineage.DatasetId::new("test", "y")
  let z = @moonlineage.DatasetId::new("test", "z")
  let consumes_x = @moonlineage.LineageEvent::new(
    "2026-12-11T10:00:00Z",
    "https://example.com/producer",
    @moonlineage.Complete,
    "61111111-1111-4111-8111-111111111111",
    @moonlineage.JobId::new("test", "consumes_x"),
    [@moonlineage.DatasetRef::new(x)],
    [@moonlineage.DatasetRef::new(y)],
  )
  let unrelated_copy = @moonlineage.LineageEvent::new(
    "2026-12-11T10:01:00Z",
    "https://example.com/producer",
    @moonlineage.Complete,
    "62222222-2222-4222-8222-222222222222",
    @moonlineage.JobId::new("test", "unrelated_copy"),
    [@moonlineage.DatasetRef::new(z)],
    [@moonlineage.DatasetRef::new(y)],
  )
  ignore(graph.ingest([consumes_x, unrelated_copy]))
  assert_eq(graph.impacted_jobs(x), [
    @moonlineage.JobId::new("test", "consumes_x"),
  ])
}

///|
test "upstream jobs exclude a sibling consumer of the same source" {
  let graph = @moonlineage.LineageGraph::new()
  let source = @moonlineage.DatasetId::new("test", "source")
  let middle = @moonlineage.DatasetId::new("test", "middle")
  let target = @moonlineage.DatasetId::new("test", "target")
  let sibling = @moonlineage.DatasetId::new("test", "sibling")
  let build_middle = @moonlineage.LineageEvent::new(
    "2026-12-11T11:00:00Z",
    "https://example.com/producer",
    @moonlineage.Complete,
    "63333333-3333-4333-8333-333333333333",
    @moonlineage.JobId::new("test", "build_middle"),
    [@moonlineage.DatasetRef::new(source)],
    [@moonlineage.DatasetRef::new(middle)],
  )
  let build_target = @moonlineage.LineageEvent::new(
    "2026-12-11T11:01:00Z",
    "https://example.com/producer",
    @moonlineage.Complete,
    "64444444-4444-4444-8444-444444444444",
    @moonlineage.JobId::new("test", "build_target"),
    [@moonlineage.DatasetRef::new(middle)],
    [@moonlineage.DatasetRef::new(target)],
  )
  let sibling_consumer = @moonlineage.LineageEvent::new(
    "2026-12-11T11:02:00Z",
    "https://example.com/producer",
    @moonlineage.Complete,
    "65555555-5555-4555-8555-555555555555",
    @moonlineage.JobId::new("test", "sibling_consumer"),
    [@moonlineage.DatasetRef::new(middle)],
    [@moonlineage.DatasetRef::new(sibling)],
  )
  ignore(graph.ingest([build_middle, build_target, sibling_consumer]))
  assert_eq(graph.upstream_jobs(target), [
    @moonlineage.JobId::new("test", "build_middle"),
    @moonlineage.JobId::new("test", "build_target"),
  ])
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
  assert_eq(decoded.schema[1].nullable, Some(true))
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
    #|{"eventType":"COMPLETE","eventTime":"2026-12-03T11:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","x-run":{"attempt":1},"facets":{"nominalTime":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-0-0/NominalTimeRunFacet.json","nominalStartTime":"2026-12-03T10:00:00Z"}}},"job":{"namespace":"jobs","name":"clean","x-job":{"team":"data-platform"},"facets":{"documentation":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-0-0/DocumentationJobFacet.json","description":"cleans orders"}}},"inputs":[{"namespace":"s3","name":"raw/orders","facets":{},"inputFacets":{"dataQualityMetrics":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-0-3/DataQualityMetricsInputDatasetFacet.json","rowCount":1,"columnMetrics":{}}}}],"outputs":[{"namespace":"s3","name":"curated/orders","facets":{"schema":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-2-0/SchemaDatasetFacet.json#/$defs/SchemaDatasetFacet","fields":[{"name":"id","type":"LONG","nullable":false,"description":"order id","ordinal_position":1,"fields":[{"name":"part","type":"STRING"}]}]}},"outputFacets":{"outputStatistics":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-0-1/OutputStatisticsOutputDatasetFacet.json","rowCount":2}},"x-custom":"preserved"}],"x-extension":{"version":1}}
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

///|
test "all RunEvent states are accepted and encoded" {
  for
    pair in [
      ("START", @moonlineage.Start),
      ("RUNNING", @moonlineage.Running),
      ("COMPLETE", @moonlineage.Complete),
      ("ABORT", @moonlineage.Abort),
      ("FAIL", @moonlineage.Fail),
      ("OTHER", @moonlineage.Other),
    ] {
    assert_eq(@moonlineage.RunState::parse(pair.0), Some(pair.1))
    assert_eq(pair.1.event_type(), pair.0)
  }
}

///|
test "repeated states with different payloads are retained" {
  let graph = @moonlineage.LineageGraph::new()
  let base = sample_event()
  let running_one = @moonlineage.LineageEvent::new(
    "2026-12-03T08:01:00Z",
    base.producer,
    @moonlineage.Running,
    base.run_id,
    base.job,
    base.inputs,
    base.outputs,
  )
  let running_two = @moonlineage.LineageEvent::new(
    "2026-12-03T08:02:00Z",
    base.producer,
    @moonlineage.Running,
    base.run_id,
    base.job,
    base.inputs,
    base.outputs,
  )
  assert_eq(graph.ingest([running_one, running_two]), 2)
  assert_eq(graph.event_count(), 2)
  assert_eq(graph.job_count(), 1)
  assert_eq(graph.dataset_count(), 2)
}

///|
test "compatibility rejects malformed run IDs and schema versions" {
  let invalid_uuid =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-03T11:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"not-a-uuid"},"job":{"namespace":"jobs","name":"clean"}}
  match @moonlineage.decode_run_event_text(invalid_uuid) {
    Ok(_) => fail("expected invalid UUID to fail")
    Err(message) => assert_true(message.contains("runId"))
  }
  let invalid_version =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-03T11:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/1-0-5/OpenLineage.json#/definitions/RunEvent","run":{"runId":"dddddddd-dddd-4ddd-8ddd-dddddddddddd"},"job":{"namespace":"jobs","name":"clean"}}
  match @moonlineage.decode_run_event_text(invalid_version) {
    Ok(_) => fail("expected unsupported schema version to fail")
    Err(message) => assert_true(message.contains("unsupported"))
  }
  let invalid_time =
    #|{"eventType":"COMPLETE","eventTime":"2026-02-31T11:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"ffffffff-ffff-4fff-8fff-ffffffffffff"},"job":{"namespace":"jobs","name":"clean"}}
  match @moonlineage.decode_run_event_text(invalid_time) {
    Ok(_) => fail("expected invalid date-time to fail")
    Err(message) => assert_true(message.contains("eventTime"))
  }
}

///|
test "nullability changes are reported" {
  let changes = @moonlineage.diff_schema(
    [@moonlineage.SchemaField::new("note", "STRING", false)],
    [@moonlineage.SchemaField::new("note", "STRING", true)],
  )
  assert_eq(changes.length(), 1)
  assert_eq(changes[0], @moonlineage.NullabilityChanged("note", false, true))
  assert_eq(changes[0].describe(), "changed nullability of note: false -> true")
}

///|
test "absent nullability and explicit empty types stay intact during round trip" {
  let source =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-03T13:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee"},"job":{"namespace":"jobs","name":"clean"},"outputs":[{"namespace":"s3","name":"curated/orders","facets":{"schema":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-2-0/SchemaDatasetFacet.json#/$defs/SchemaDatasetFacet","fields":[{"name":"id","type":"LONG"},{"name":"empty_type","type":""}]}}}]}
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
fn status_event(
  event_time : String,
  state : @moonlineage.RunState,
  run_id : String,
  job : @moonlineage.JobId,
) -> @moonlineage.LineageEvent {
  @moonlineage.LineageEvent::new(
    event_time,
    "https://example.com/producer",
    state,
    run_id,
    job,
    [
      @moonlineage.DatasetRef::new(
        @moonlineage.DatasetId::new("s3", "raw/orders"),
      ),
    ],
    [
      @moonlineage.DatasetRef::new(
        @moonlineage.DatasetId::new("s3", "curated/orders"),
      ),
    ],
  )
}

///|
test "older event arrival does not regress current job state" {
  let graph = @moonlineage.LineageGraph::new()
  let job = @moonlineage.JobId::new("orders", "clean")
  let run_id = "10000000-0000-4000-8000-000000000001"
  let complete = status_event(
    "2026-12-08T10:10:00Z",
    @moonlineage.Complete,
    run_id,
    job,
  )
  let stale_running = status_event(
    "2026-12-08T10:00:00Z",
    @moonlineage.Running,
    run_id,
    job,
  )
  ignore(graph.ingest([complete, stale_running]))
  let status = graph.job_status(job).unwrap()
  assert_eq(status.lifecycle_state, @moonlineage.Succeeded)
  assert_eq(status.latest_event_type, Some(@moonlineage.Complete))
  assert_eq(status.latest_event_time, Some("2026-12-08T10:10:00Z"))
  assert_eq(status.active_runs, 0)
}

///|
test "newer run controls job state while older runs remain terminal" {
  let graph = @moonlineage.LineageGraph::new()
  let job = @moonlineage.JobId::new("orders", "clean")
  let completed_run = "20000000-0000-4000-8000-000000000002"
  let active_run = "30000000-0000-4000-8000-000000000003"
  ignore(
    graph.ingest([
      status_event(
        "2026-12-08T10:00:00Z",
        @moonlineage.Start,
        completed_run,
        job,
      ),
      status_event(
        "2026-12-08T10:10:00Z",
        @moonlineage.Complete,
        completed_run,
        job,
      ),
      status_event("2026-12-08T11:00:00Z", @moonlineage.Start, active_run, job),
    ]),
  )
  let status = graph.job_status(job).unwrap()
  assert_eq(status.current_run_id, Some(active_run))
  assert_eq(status.lifecycle_state, @moonlineage.Active)
  assert_eq(status.active_runs, 1)
}

///|
test "metadata OTHER does not rewrite terminal lifecycle" {
  let graph = @moonlineage.LineageGraph::new()
  let job = @moonlineage.JobId::new("orders", "clean")
  let run_id = "40000000-0000-4000-8000-000000000004"
  ignore(
    graph.ingest([
      status_event("2026-12-08T10:00:00Z", @moonlineage.Complete, run_id, job),
      status_event("2026-12-08T10:05:00Z", @moonlineage.Other, run_id, job),
    ]),
  )
  let status = graph.job_status(job).unwrap()
  assert_eq(status.lifecycle_state, @moonlineage.Succeeded)
  assert_eq(status.latest_event_type, Some(@moonlineage.Other))
}

///|
test "event chronology is UTC-normalized and ties use ingestion order" {
  let graph = @moonlineage.LineageGraph::new()
  let job = @moonlineage.JobId::new("orders", "clean")
  let run_id = "50000000-0000-4000-8000-000000000005"
  let local_complete = status_event(
    "2026-12-08T10:00:00+08:00",
    @moonlineage.Complete,
    run_id,
    job,
  )
  let utc_running = status_event(
    "2026-12-08T02:00:00Z",
    @moonlineage.Running,
    run_id,
    job,
  )
  ignore(graph.ingest([local_complete, utc_running]))
  let status = graph.job_status(job).unwrap()
  assert_eq(status.lifecycle_state, @moonlineage.Active)
  assert_eq(status.latest_event_type, Some(@moonlineage.Running))
}

///|
test "abort and fail map to distinct terminal states" {
  let job = @moonlineage.JobId::new("orders", "clean")
  let abort_graph = @moonlineage.LineageGraph::new()
  ignore(
    abort_graph.ingest([
      status_event(
        "2026-12-08T10:00:00Z",
        @moonlineage.Abort,
        "60000000-0000-4000-8000-000000000006",
        job,
      ),
    ]),
  )
  assert_eq(
    abort_graph.job_status(job).unwrap().lifecycle_state,
    @moonlineage.Aborted,
  )
  let fail_graph = @moonlineage.LineageGraph::new()
  ignore(
    fail_graph.ingest([
      status_event(
        "2026-12-08T10:00:00Z",
        @moonlineage.Fail,
        "70000000-0000-4000-8000-000000000007",
        job,
      ),
    ]),
  )
  assert_eq(
    fail_graph.job_status(job).unwrap().lifecycle_state,
    @moonlineage.Failed,
  )
}

///|
test "DatasetEvent round trips without losing extensions" {
  let source =
    #|{"eventTime":"2026-12-09T10:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/DatasetEvent","dataset":{"namespace":"s3","name":"raw/orders","x-dataset":"kept"},"x-extension":{"owner":"data-team"}}
  let event = match @moonlineage.decode_openlineage_event_text(source) {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  assert_true(event is @moonlineage.Dataset(_))
  assert_eq(
    @json.parse(@moonlineage.encode_openlineage_event_text(event)),
    @json.parse(source),
  )
  assert_eq(
    @moonlineage.encode_openlineage_event_text(event),
    @moonlineage.encode_openlineage_event(event).stringify(),
  )
}

///|
test "JobEvent round trips and contributes static lineage" {
  let source =
    #|{"eventTime":"2026-12-09T10:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent","job":{"namespace":"orders","name":"clean","x-job":"kept"},"inputs":[{"namespace":"s3","name":"raw/orders"}],"outputs":[{"namespace":"s3","name":"curated/orders"}]}
  let event = match @moonlineage.decode_openlineage_event_text(source) {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  assert_eq(
    @json.parse(@moonlineage.encode_openlineage_event_text(event)),
    @json.parse(source),
  )
  assert_eq(
    @moonlineage.encode_openlineage_event_text(event),
    @moonlineage.encode_openlineage_event(event).stringify(),
  )
  let graph = @moonlineage.LineageGraph::new()
  graph.apply_openlineage_event(event)
  assert_eq(
    graph.downstream_datasets(@moonlineage.DatasetId::new("s3", "raw/orders")),
    [@moonlineage.DatasetId::new("s3", "curated/orders")],
  )
}

///|
test "ambiguous runs with dataset payload are rejected" {
  let source =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-09T10:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"88888888-8888-4888-8888-888888888888"},"job":{"namespace":"orders","name":"clean"},"dataset":{"namespace":"s3","name":"bad"}}
  match @moonlineage.decode_openlineage_event_text(source) {
    Ok(_) => fail("expected ambiguous event to fail")
    Err(message) => assert_true(message.contains("both run and dataset"))
  }
}

///|
test "direct RunEvent decoding rejects dataset payloads" {
  let source =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-20T10:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","run":{"runId":"88888888-8888-4888-8888-888888888888"},"job":{"namespace":"orders","name":"clean"},"dataset":{"namespace":"s3","name":"bad"}}
  match @moonlineage.decode_run_event_text(source) {
    Ok(_) => fail("expected direct text decoding to reject dataset payload")
    Err(message) => assert_true(message.contains("both run and dataset"))
  }
  match @moonlineage.decode_run_event(@json.parse(source)) {
    Ok(_) => fail("expected direct parsed decoding to reject dataset payload")
    Err(message) => assert_true(message.contains("both run and dataset"))
  }
}

///|
test "schema ordinal_position checks exact decimal integers" {
  let valid =
    #|{"fields":[{"name":"scaled","type":"LONG","ordinal_position":1.2e1},{"name":"integer","type":"LONG","ordinal_position":100.00},{"name":"zero","type":"LONG","ordinal_position":-0.0},{"name":"zero-exp","type":"LONG","ordinal_position":0e-999},{"name":"neg-zero-exp","type":"LONG","ordinal_position":-1e-0},{"name":"huge","type":"LONG","ordinal_position":1e400}]}
  let fields = @moonlineage.decode_schema_text(valid).unwrap()
  assert_eq(fields.length(), 6)
  for invalid in ["9007199254740992.5", "1e-400", "1.00000000000000000001"] {
    let source = "{\"fields\":[{\"name\":\"id\",\"type\":\"LONG\",\"ordinal_position\":" +
      invalid +
      "}]}"
    match @moonlineage.decode_schema_text(source) {
      Ok(_) =>
        fail("expected non-integer ordinal_position '\{invalid}' to fail")
      Err(message) => assert_true(message.contains("ordinal_position"))
    }
  }
}

///|
test "declared RunEvent does not fall back to JobEvent decoding" {
  let source =
    #|{"eventType":"COMPLETE","eventTime":"2026-12-13T23:30:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent","job":{"namespace":"orders","name":"clean"}}
  match @moonlineage.decode_openlineage_event_text(source) {
    Ok(_) => fail("expected declared RunEvent without run to fail")
    Err(message) => assert_true(message.contains("$.run"))
  }
}

///|
fn sample_job_event() -> Result[@moonlineage.OpenLineageEvent, String] {
  let source =
    #|{"eventTime":"2026-12-09T10:05:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent","job":{"namespace":"orders","name":"clean"},"inputs":[{"namespace":"s3","name":"raw/orders"}],"outputs":[{"namespace":"s3","name":"curated/orders"}]}
  @moonlineage.decode_openlineage_event_text(source)
}

///|
test "snapshot replay is deterministic and lossless" {
  let original = @moonlineage.LineageGraph::new()
  ignore(original.apply(sample_event()))
  let job_event = match sample_job_event() {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  original.apply_openlineage_event(job_event)
  let snapshot = original.snapshot_json_text()
  let first = match @moonlineage.replay_snapshot_json_text(snapshot) {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  let canonical = first.snapshot_json_text()
  let second = match @moonlineage.replay_snapshot_json_text(canonical) {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  assert_eq(@json.parse(snapshot), @json.parse(canonical))
  assert_eq(second, first)
  assert_eq(
    first.downstream_datasets(@moonlineage.DatasetId::new("s3", "raw/orders")),
    second.downstream_datasets(@moonlineage.DatasetId::new("s3", "raw/orders")),
  )
}

///|
test "snapshot version and nested event errors are rejected" {
  let wrong_version =
    #|{"schema":"moonlineage.snapshot.v999","openlineageSpecVersion":"2.0.2","events":[]}
  match @moonlineage.replay_snapshot_json_text(wrong_version) {
    Ok(_) => fail("expected unsupported snapshot version to fail")
    Err(message) => assert_true(message.contains("unsupported"))
  }
  let invalid_event =
    #|{"schema":"moonlineage.snapshot.v1","openlineageSpecVersion":"2.0.2","events":[{"eventType":"COMPLETE","eventTime":"2026-12-09T10:00:00Z","producer":"https://example.com/producer","run":{"runId":"99999999-9999-4999-8999-999999999999"},"job":{"namespace":"orders","name":"clean"}}]}
  match @moonlineage.replay_snapshot_json_text(invalid_event) {
    Ok(_) => fail("expected invalid nested event to fail")
    Err(message) => assert_true(message.contains("events[0]"))
  }
}

///|
test "schema compatibility classifies additive and breaking changes" {
  let additive = @moonlineage.schema_compatibility_report(
    [@moonlineage.SchemaField::new("id", "LONG", false)],
    [
      @moonlineage.SchemaField::new("id", "LONG", false),
      @moonlineage.SchemaField::new("note", "STRING", true),
    ],
  )
  assert_eq(additive.severity, @moonlineage.Compatible)
  assert_eq(additive.compatible(), true)
  let breaking = @moonlineage.schema_compatibility_report(
    [
      @moonlineage.SchemaField::new("id", "LONG", false),
      @moonlineage.SchemaField::new("amount", "DECIMAL", false),
    ],
    [@moonlineage.SchemaField::new("id", "STRING", false)],
  )
  assert_eq(breaking.severity, @moonlineage.Breaking)
  assert_eq(breaking.compatible(), false)
  assert_eq(breaking.changes.length(), 2)
}

///|
test "schema compatibility distinguishes loosening and tightening nullability" {
  let loosened = @moonlineage.schema_compatibility_report(
    [@moonlineage.SchemaField::new("note", "STRING", false)],
    [@moonlineage.SchemaField::new("note", "STRING", true)],
  )
  assert_eq(loosened.severity, @moonlineage.Warning)
  assert_eq(loosened.compatible(), true)
  let tightened = @moonlineage.schema_compatibility_report(
    [@moonlineage.SchemaField::new("note", "STRING", true)],
    [@moonlineage.SchemaField::new("note", "STRING", false)],
  )
  assert_eq(tightened.severity, @moonlineage.Breaking)
  assert_eq(tightened.compatible(), false)
}

///|
test "schema document accepts OpenLineage facet shape and rejects duplicates" {
  let source =
    #|{"facets":{"schema":{"fields":[{"name":"id","type":"LONG","nullable":false}]}}}
  let fields = match @moonlineage.decode_schema_text(source) {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  assert_eq(fields.length(), 1)
  assert_eq(fields[0].name, "id")
  let duplicate =
    #|{"fields":[{"name":"id","type":"LONG"},{"name":"id","type":"STRING"}]}
  match @moonlineage.decode_schema_text(duplicate) {
    Ok(_) => fail("expected duplicate field to fail")
    Err(message) => assert_true(message.contains("duplicate"))
  }
  let named_schema =
    #|{"name":"orders_schema","fields":[{"name":"id","type":"LONG"}]}
  let named = match @moonlineage.decode_schema_text(named_schema) {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  assert_eq(named.length(), 1)
  let dataset_without_schema =
    #|{"namespace":"s3","name":"curated/orders","facets":{}}
  match @moonlineage.decode_schema_text(dataset_without_schema) {
    Ok(_) => fail("expected a dataset without a schema facet to fail")
    Err(message) => assert_true(message.contains("$.facets.schema"))
  }
}

///|
fn parse_column_report(source : StringView) -> @moonlineage.ColumnLineageReport {
  @moonlineage.parse_column_lineage_sql(source).unwrap()
}

///|
test "column lineage supports direct projection and alias" {
  let report = parse_column_report(
    (
      #|SELECT customer_id AS customer, amount FROM orders
    ),
  )
  assert_eq(report.source_tables, ["orders"])
  assert_eq(report.outputs.length(), 2)
  assert_eq(report.outputs[0].output, "customer")
  assert_eq(report.outputs[0].inputs, [
    @moonlineage.ColumnSource::new("orders", "customer_id"),
  ])
  assert_eq(report.outputs[1].inputs, [
    @moonlineage.ColumnSource::new("orders", "amount"),
  ])
}

///|
test "column lineage resolves one inner join" {
  let report = parse_column_report(
    (
      #|SELECT o.id AS order_id, c.name AS customer_name FROM orders AS o INNER JOIN customers AS c ON o.customer_id = c.id
    ),
  )
  assert_eq(report.source_tables, ["orders", "customers"])
  assert_eq(report.outputs[0].inputs, [
    @moonlineage.ColumnSource::new("orders", "id"),
  ])
  assert_eq(report.outputs[1].inputs, [
    @moonlineage.ColumnSource::new("customers", "name"),
  ])
}

///|
test "column lineage combines UNION ALL inputs by output position" {
  let report = parse_column_report(
    (
      #|SELECT id AS order_id FROM current_orders UNION ALL SELECT legacy_id AS order_id FROM legacy_orders
    ),
  )
  assert_eq(report.source_tables, ["current_orders", "legacy_orders"])
  assert_eq(report.outputs.length(), 1)
  assert_eq(report.outputs[0].inputs, [
    @moonlineage.ColumnSource::new("current_orders", "id"),
    @moonlineage.ColumnSource::new("legacy_orders", "legacy_id"),
  ])
}

///|
test "column lineage rejects CTE and star projection" {
  let cte =
    #|WITH recent AS (SELECT id FROM orders) SELECT id FROM recent
  match @moonlineage.parse_column_lineage_sql(cte) {
    Ok(_) => fail("expected CTE to be rejected")
    Err(message) => assert_true(message.contains("WITH/CTE"))
  }
  let star =
    #|SELECT * FROM orders
  match @moonlineage.parse_column_lineage_sql(star) {
    Ok(_) => fail("expected star projection to be rejected")
    Err(message) => assert_true(message.contains("SELECT *"))
  }
}

///|
test "column lineage rejects outer joins explicitly" {
  let sql =
    #|SELECT o.id FROM orders AS o LEFT JOIN customers AS c ON o.customer_id = c.id
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected LEFT JOIN to be rejected")
    Err(message) => assert_true(message.contains("'left'"))
  }
}

///|
test "column lineage rejects ambiguous join projections" {
  let sql =
    #|SELECT id FROM orders AS o INNER JOIN customers AS c ON o.customer_id = c.id
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected ambiguous projection to be rejected")
    Err(message) => assert_true(message.contains("ambiguous"))
  }
}

///|
test "column lineage rejects duplicate output aliases" {
  let sql =
    #|SELECT id AS value, amount AS value FROM orders
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected duplicate output alias to be rejected")
    Err(message) => assert_true(message.contains("duplicate output"))
  }
}

///|
test "column lineage rejects expressions not in the subset" {
  let sql =
    #|SELECT SUM(amount) AS total FROM orders
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected function expression to be rejected")
    Err(message) => assert_true(message.contains("function/expression"))
  }
}

///|
test "column lineage rejects truncated join conditions and duplicate aliases" {
  let truncated =
    #|SELECT o.id FROM orders AS o INNER JOIN customers AS c ON o.customer_id = c.
  match @moonlineage.parse_column_lineage_sql(truncated) {
    Ok(_) => fail("expected truncated join condition to be rejected")
    Err(message) => assert_true(message.contains("right join column name"))
  }
  let duplicate_alias =
    #|SELECT x.id FROM orders AS x INNER JOIN customers AS x ON x.id = x.id
  match @moonlineage.parse_column_lineage_sql(duplicate_alias) {
    Ok(_) => fail("expected duplicate source alias to be rejected")
    Err(message) => assert_true(message.contains("duplicate source alias"))
  }
}

///|
test "schema diff does not invent nullability when both values are absent" {
  let changes = @moonlineage.diff_schema(
    [@moonlineage.SchemaField::from_openlineage("id", "LONG", None)],
    [@moonlineage.SchemaField::from_openlineage("id", "LONG", None)],
  )
  assert_eq(changes.length(), 0)
}

///|
test "schema compatibility treats two absent nullability values as compatible" {
  let report = @moonlineage.schema_compatibility_report(
    [@moonlineage.SchemaField::from_openlineage("id", "LONG", None)],
    [@moonlineage.SchemaField::from_openlineage("id", "LONG", None)],
  )
  assert_eq(report.severity, @moonlineage.Compatible)
  assert_eq(report.changes.length(), 0)
}

///|
test "DatasetEvent adds a dataset without inventing a job" {
  let event = match
    @moonlineage.decode_openlineage_event_text(
      (
        #|{"eventTime":"2026-12-14T23:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/DatasetEvent","dataset":{"namespace":"s3","name":"catalog/orders"}}
      ),
    ) {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  let graph = @moonlineage.LineageGraph::new()
  graph.apply_openlineage_event(event)
  assert_eq(graph.job_count(), 0)
  assert_eq(graph.dataset_count(), 1)
}

///|
test "JobEvent updates accumulate distinct datasets" {
  let first = match
    @moonlineage.decode_openlineage_event_text(
      (
        #|{"eventTime":"2026-12-14T23:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent","job":{"namespace":"orders","name":"clean"},"inputs":[{"namespace":"s3","name":"a"}],"outputs":[{"namespace":"s3","name":"b"}]}
      ),
    ) {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  let second = match
    @moonlineage.decode_openlineage_event_text(
      (
        #|{"eventTime":"2026-12-14T23:01:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent","job":{"namespace":"orders","name":"clean"},"inputs":[{"namespace":"s3","name":"c"}],"outputs":[{"namespace":"s3","name":"d"}]}
      ),
    ) {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  let graph = @moonlineage.LineageGraph::new()
  graph.apply_openlineage_event(first)
  graph.apply_openlineage_event(second)
  assert_eq(graph.downstream_datasets(@moonlineage.DatasetId::new("s3", "a")), [
    @moonlineage.DatasetId::new("s3", "b"),
    @moonlineage.DatasetId::new("s3", "d"),
  ])
  assert_eq(graph.impacted_jobs(@moonlineage.DatasetId::new("s3", "c")), [
    @moonlineage.JobId::new("orders", "clean"),
  ])
}

///|
test "a consumer job with no outputs is still impacted" {
  let graph = @moonlineage.LineageGraph::new()
  let input = @moonlineage.DatasetId::new("s3", "input")
  let event = @moonlineage.LineageEvent::new(
    "2026-12-14T23:00:00Z",
    "https://example.com/producer",
    @moonlineage.Complete,
    "81111111-1111-4111-8111-111111111111",
    @moonlineage.JobId::new("sink", "consume"),
    [@moonlineage.DatasetRef::new(input)],
    [],
  )
  ignore(graph.ingest([event]))
  assert_eq(graph.downstream_datasets(input), [])
  assert_eq(graph.impacted_jobs(input), [
    @moonlineage.JobId::new("sink", "consume"),
  ])
}

///|
test "a source job with no inputs is still an upstream producer" {
  let graph = @moonlineage.LineageGraph::new()
  let output = @moonlineage.DatasetId::new("s3", "produced")
  let event = @moonlineage.LineageEvent::new(
    "2026-12-14T23:00:00Z",
    "https://example.com/producer",
    @moonlineage.Complete,
    "82222222-2222-4222-8222-222222222222",
    @moonlineage.JobId::new("source", "produce"),
    [],
    [@moonlineage.DatasetRef::new(output)],
  )
  ignore(graph.ingest([event]))
  assert_eq(graph.upstream_datasets(output), [])
  assert_eq(graph.upstream_jobs(output), [
    @moonlineage.JobId::new("source", "produce"),
  ])
}

///|
test "queries for an unknown dataset return empty deterministic results" {
  let graph = @moonlineage.LineageGraph::new()
  let unknown = @moonlineage.DatasetId::new("missing", "dataset")
  assert_eq(graph.direct_upstream_datasets(unknown), [])
  assert_eq(graph.direct_downstream_datasets(unknown), [])
  assert_eq(graph.upstream_datasets(unknown), [])
  assert_eq(graph.downstream_datasets(unknown), [])
  assert_eq(graph.upstream_jobs(unknown), [])
  assert_eq(graph.impacted_jobs(unknown), [])
}

///|
test "snapshot JSON rejects duplicate keys" {
  let duplicate =
    #|{"schema":"moonlineage.snapshot.v1","schema":"moonlineage.snapshot.v1","openlineageSpecVersion":"2.0.2","events":[]}
  match @moonlineage.replay_snapshot_json_text(duplicate) {
    Ok(_) => fail("expected duplicate snapshot key to fail")
    Err(message) => assert_true(message.contains("Duplicate key"))
  }
}

///|
test "column lineage accepts one trailing semicolon only" {
  let valid =
    #|SELECT id FROM orders;
  let report = parse_column_report(valid)
  assert_eq(report.outputs.length(), 1)
  let invalid =
    #|SELECT id FROM orders;;
  match @moonlineage.parse_column_lineage_sql(invalid) {
    Ok(_) => fail("expected duplicate semicolon to fail")
    Err(message) => assert_true(message.contains("unexpected token"))
  }
}

///|
test "column lineage rejects unsupported non-ASCII identifiers" {
  let sql =
    #|SELECT naïve FROM orders
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected non-ASCII identifier to fail")
    Err(message) => assert_true(message.contains("unsupported SQL character"))
  }
}

///|
test "self-loop traversal terminates and both directions include its job" {
  let graph = @moonlineage.LineageGraph::new()
  let dataset = @moonlineage.DatasetId::new("test", "loop")
  let job = @moonlineage.JobId::new("test", "loop_job")
  let event = @moonlineage.LineageEvent::new(
    "2026-12-14T23:00:00Z",
    "https://example.com/producer",
    @moonlineage.Complete,
    "83333333-3333-4333-8333-333333333333",
    job,
    [@moonlineage.DatasetRef::new(dataset)],
    [@moonlineage.DatasetRef::new(dataset)],
  )
  ignore(graph.ingest([event]))
  assert_eq(graph.downstream_datasets(dataset), [])
  assert_eq(graph.upstream_datasets(dataset), [])
  assert_eq(graph.impacted_jobs(dataset), [job])
  assert_eq(graph.upstream_jobs(dataset), [job])
}

///|
test "direct graph queries deduplicate datasets and retain job insertion order" {
  let graph = @moonlineage.LineageGraph::new()
  let input = @moonlineage.DatasetId::new("test", "input")
  let output = @moonlineage.DatasetId::new("test", "output")
  let first = @moonlineage.LineageEvent::new(
    "2026-12-14T23:00:00Z",
    "https://example.com/producer",
    @moonlineage.Complete,
    "84444444-4444-4444-8444-444444444444",
    @moonlineage.JobId::new("test", "first"),
    [@moonlineage.DatasetRef::new(input)],
    [@moonlineage.DatasetRef::new(output)],
  )
  let second = @moonlineage.LineageEvent::new(
    "2026-12-14T23:01:00Z",
    "https://example.com/producer",
    @moonlineage.Complete,
    "85555555-5555-4555-8555-555555555555",
    @moonlineage.JobId::new("test", "second"),
    [@moonlineage.DatasetRef::new(input)],
    [@moonlineage.DatasetRef::new(output)],
  )
  ignore(graph.ingest([first, second]))
  assert_eq(graph.direct_downstream_datasets(input), [output])
  assert_eq(graph.impacted_jobs(input), [
    @moonlineage.JobId::new("test", "first"),
    @moonlineage.JobId::new("test", "second"),
  ])
}

///|
test "schema diff ignores field reordering" {
  let before = [
    @moonlineage.SchemaField::new("id", "LONG", false),
    @moonlineage.SchemaField::new("amount", "DECIMAL", false),
  ]
  let after = [
    @moonlineage.SchemaField::new("amount", "DECIMAL", false),
    @moonlineage.SchemaField::new("id", "LONG", false),
  ]
  assert_eq(@moonlineage.diff_schema(before, after).length(), 0)
}

///|
test "schema compatibility classifies an added non-null field as compatible" {
  let report = @moonlineage.schema_compatibility_report(
    [@moonlineage.SchemaField::new("id", "LONG", false)],
    [
      @moonlineage.SchemaField::new("id", "LONG", false),
      @moonlineage.SchemaField::new("currency", "STRING", false),
    ],
  )
  assert_eq(report.severity, @moonlineage.Compatible)
  assert_eq(report.changes, [@moonlineage.Added("currency", "STRING")])
}

///|
test "run status for an unknown run identity is absent" {
  let graph = @moonlineage.LineageGraph::new()
  assert_eq(
    graph.run_status(
      "86666666-6666-4666-8666-666666666666",
      @moonlineage.JobId::new("test", "missing"),
    ),
    None,
  )
}

///|
test "snapshot retains one accepted copy of a duplicate event" {
  let graph = @moonlineage.LineageGraph::new()
  let event = sample_event()
  assert_eq(graph.ingest([event, event]), 1)
  let snapshot = graph.snapshot_json_text()
  let replayed = match @moonlineage.replay_snapshot_json_text(snapshot) {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  assert_eq(replayed.loaded_event_count(), 1)
  assert_eq(replayed.event_count(), 1)
}

///|
test "DatasetEvent with schema facet round trips losslessly" {
  let source =
    #|{"eventTime":"2026-12-14T23:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/DatasetEvent","dataset":{"namespace":"s3","name":"curated/orders","facets":{"schema":{"_producer":"https://example.com/producer","_schemaURL":"https://openlineage.io/spec/facets/1-2-0/SchemaDatasetFacet.json#/$defs/SchemaDatasetFacet","fields":[{"name":"id","type":"LONG","nullable":false}]}}}}
  let event = match @moonlineage.decode_openlineage_event_text(source) {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  assert_eq(
    @json.parse(@moonlineage.encode_openlineage_event_text(event)),
    @json.parse(source),
  )
}

///|
test "JobEvent preserves explicitly empty input and output arrays" {
  let source =
    #|{"eventTime":"2026-12-14T23:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent","job":{"namespace":"jobs","name":"empty"},"inputs":[],"outputs":[]}
  let event = match @moonlineage.decode_openlineage_event_text(source) {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  assert_eq(
    @json.parse(@moonlineage.encode_openlineage_event_text(event)),
    @json.parse(source),
  )
}

///|
test "declared JobEvent cannot silently decode as DatasetEvent" {
  let source =
    #|{"eventTime":"2026-12-14T23:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent","dataset":{"namespace":"s3","name":"bad"}}
  match @moonlineage.decode_openlineage_event_text(source) {
    Ok(_) => fail("expected declared JobEvent without job to fail")
    Err(message) => assert_true(message.contains("$.job"))
  }
}

///|
test "declared DatasetEvent cannot silently decode as JobEvent" {
  let source =
    #|{"eventTime":"2026-12-14T23:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/DatasetEvent","job":{"namespace":"s3","name":"bad"}}
  match @moonlineage.decode_openlineage_event_text(source) {
    Ok(_) => fail("expected declared DatasetEvent without dataset to fail")
    Err(message) => assert_true(message.contains("$.dataset"))
  }
}

///|
test "schema compatibility reports nested additions and type changes" {
  let before_source =
    #|{"fields":[{"name":"address","type":"STRUCT","nullable":false,"fields":[{"name":"zip","type":"STRING","nullable":false},{"name":"geo","type":"STRUCT","fields":[{"name":"lat","type":"DECIMAL"}]}]}]}
  let after_source =
    #|{"fields":[{"name":"address","type":"STRUCT","nullable":false,"fields":[{"name":"zip","type":"LONG","nullable":false},{"name":"geo","type":"STRUCT","fields":[{"name":"lat","type":"DECIMAL"},{"name":"lng","type":"DECIMAL"}]},{"name":"country","type":"STRING"}]}]}
  let before = match @moonlineage.decode_schema_text(before_source) {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  let after = match @moonlineage.decode_schema_text(after_source) {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  let report = @moonlineage.schema_compatibility_report(before, after)
  assert_eq(report.severity, @moonlineage.Breaking)
  assert_eq(report.changes, [
    @moonlineage.TypeChanged("address.zip", "STRING", "LONG"),
    @moonlineage.Added("address.geo.lng", "DECIMAL"),
    @moonlineage.Added("address.country", "STRING"),
  ])
}

///|
test "schema compatibility reports nested field removal" {
  let before_source =
    #|{"fields":[{"name":"payload","type":"STRUCT","fields":[{"name":"id","type":"LONG"},{"name":"legacy","type":"STRING"}]}]}
  let after_source =
    #|{"fields":[{"name":"payload","type":"STRUCT","fields":[{"name":"id","type":"LONG"}]}]}
  let before = @moonlineage.decode_schema_text(before_source).unwrap()
  let after = @moonlineage.decode_schema_text(after_source).unwrap()
  let report = @moonlineage.schema_compatibility_report(before, after)
  assert_eq(report.changes, [@moonlineage.Removed("payload.legacy", "STRING")])
  assert_eq(report.compatible(), false)
}

///|
test "column lineage resolves multiple inner joins and AND conditions" {
  let sql =
    #|SELECT o.id AS order_id, c.name AS customer, p.sku AS sku FROM orders AS o INNER JOIN customers AS c ON o.customer_id = c.id AND o.region_id = c.region_id INNER JOIN products AS p ON o.product_id = p.id
  let report = parse_column_report(sql)
  assert_eq(report.source_tables, ["orders", "customers", "products"])
  assert_eq(report.outputs.length(), 3)
  assert_eq(report.outputs[0].output, "order_id")
  assert_eq(report.outputs[0].inputs, [
    @moonlineage.ColumnSource::new("orders", "id"),
  ])
  assert_eq(report.outputs[1].output, "customer")
  assert_eq(report.outputs[1].inputs, [
    @moonlineage.ColumnSource::new("customers", "name"),
  ])
  assert_eq(report.outputs[2].output, "sku")
  assert_eq(report.outputs[2].inputs, [
    @moonlineage.ColumnSource::new("products", "sku"),
  ])
}

///|
test "column lineage rejects duplicate aliases across multiple joins" {
  let sql =
    #|SELECT x.id FROM orders AS x INNER JOIN customers AS c ON x.customer_id = c.id INNER JOIN products AS x ON x.id = c.id
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected duplicate alias on second join to fail")
    Err(message) => assert_true(message.contains("duplicate source alias"))
  }
}

///|
test "column lineage rejects subqueries in FROM" {
  let sql =
    #|SELECT id FROM (SELECT id FROM orders)
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected subquery to fail")
    Err(message) => assert_true(message.contains("table name"))
  }
}

///|
test "column lineage rejects WHERE explicitly" {
  let sql =
    #|SELECT id FROM orders WHERE id = amount
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected WHERE to fail")
    Err(message) => assert_true(message.contains("'where'"))
  }
}

///|
test "column lineage rejects GROUP BY explicitly" {
  let sql =
    #|SELECT id FROM orders GROUP BY id
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected GROUP BY to fail")
    Err(message) => assert_true(message.contains("'group'"))
  }
}

///|
test "column lineage rejects ORDER BY explicitly" {
  let sql =
    #|SELECT id FROM orders ORDER BY id
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected ORDER BY to fail")
    Err(message) => assert_true(message.contains("'order'"))
  }
}

///|
test "column lineage rejects LIMIT explicitly" {
  let sql =
    #|SELECT id FROM orders LIMIT amount
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected LIMIT to fail")
    Err(message) => assert_true(message.contains("'limit'"))
  }
}

///|
test "column lineage rejects UNION without ALL" {
  let sql =
    #|SELECT id FROM current_orders UNION SELECT id FROM legacy_orders
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected UNION without ALL to fail")
    Err(message) => assert_true(message.contains("only UNION ALL"))
  }
}

///|
test "column lineage rejects mismatched UNION output names" {
  let sql =
    #|SELECT id AS current_id FROM current_orders UNION ALL SELECT id AS legacy_id FROM legacy_orders
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected mismatched UNION names to fail")
    Err(message) =>
      assert_true(message.contains("must match in the same order"))
  }
}

///|
test "column lineage rejects mismatched UNION column counts" {
  let sql =
    #|SELECT id, amount FROM current_orders UNION ALL SELECT id FROM legacy_orders
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected mismatched UNION count to fail")
    Err(message) => assert_true(message.contains("same number of columns"))
  }
}

///|
test "column lineage rejects unknown table qualifiers" {
  let sql =
    #|SELECT missing.id FROM orders AS o
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected unknown qualifier to fail")
    Err(message) => assert_true(message.contains("unknown table alias"))
  }
}

///|
test "column lineage rejects a projection without FROM" {
  let sql =
    #|SELECT id
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected missing FROM to fail")
    Err(message) => assert_true(message.contains("expected FROM"))
  }
}

///|
test "column lineage rejects plain JOIN without INNER" {
  let sql =
    #|SELECT o.id FROM orders AS o JOIN customers AS c ON o.customer_id = c.id
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected plain JOIN to fail")
    Err(message) => assert_true(message.contains("'join'"))
  }
}

///|
test "column lineage rejects non-equality join tokens" {
  let sql =
    #|SELECT o.id FROM orders AS o INNER JOIN customers AS c ON o.customer_id < c.id
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected non-equality JOIN to fail")
    Err(message) => assert_true(message.contains("unsupported SQL character"))
  }
}

///|
test "nested schema reordering produces no compatibility changes" {
  let before =
    #|{"fields":[{"name":"payload","type":"STRUCT","fields":[{"name":"a","type":"LONG"},{"name":"b","type":"STRING"}]}]}
  let after =
    #|{"fields":[{"name":"payload","type":"STRUCT","fields":[{"name":"b","type":"STRING"},{"name":"a","type":"LONG"}]}]}
  let report = @moonlineage.schema_compatibility_report(
    @moonlineage.decode_schema_text(before).unwrap(),
    @moonlineage.decode_schema_text(after).unwrap(),
  )
  assert_eq(report.changes.length(), 0)
}

///|
test "nested nullability loosening reports a dotted warning" {
  let before =
    #|{"fields":[{"name":"payload","type":"STRUCT","fields":[{"name":"note","type":"STRING","nullable":false}]}]}
  let after =
    #|{"fields":[{"name":"payload","type":"STRUCT","fields":[{"name":"note","type":"STRING","nullable":true}]}]}
  let report = @moonlineage.schema_compatibility_report(
    @moonlineage.decode_schema_text(before).unwrap(),
    @moonlineage.decode_schema_text(after).unwrap(),
  )
  assert_eq(report.severity, @moonlineage.Warning)
  assert_eq(report.changes, [
    @moonlineage.NullabilityChanged("payload.note", false, true),
  ])
}

///|
test "removing a nested struct reports only the parent removal" {
  let before =
    #|{"fields":[{"name":"payload","type":"STRUCT","fields":[{"name":"a","type":"LONG"},{"name":"b","type":"STRING"}]}]}
  let after =
    #|{"fields":[]}
  let report = @moonlineage.schema_compatibility_report(
    @moonlineage.decode_schema_text(before).unwrap(),
    @moonlineage.decode_schema_text(after).unwrap(),
  )
  assert_eq(report.changes, [@moonlineage.Removed("payload", "STRUCT")])
}

///|
test "nested schema rejects duplicate child field names" {
  let source =
    #|{"fields":[{"name":"payload","type":"STRUCT","fields":[{"name":"id","type":"LONG"},{"name":"id","type":"STRING"}]}]}
  match @moonlineage.decode_schema_text(source) {
    Ok(_) => fail("expected duplicate nested field to fail")
    Err(message) => assert_true(message.contains("duplicate field"))
  }
}

///|
test "duplicate DatasetEvent is idempotent" {
  let source =
    #|{"eventTime":"2026-12-15T23:00:00Z","producer":"https://example.com/producer","schemaURL":"https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/DatasetEvent","dataset":{"namespace":"s3","name":"catalog/orders"}}
  let event = @moonlineage.decode_openlineage_event_text(source).unwrap()
  let graph = @moonlineage.LineageGraph::new()
  graph.apply_openlineage_event(event)
  graph.apply_openlineage_event(event)
  assert_eq(graph.loaded_event_count(), 1)
  assert_eq(graph.source_events().length(), 1)
  assert_eq(graph.dataset_count(), 1)
  assert_eq(graph.job_count(), 0)
  let replayed = @moonlineage.replay_snapshot_json_text(
    graph.snapshot_json_text(),
  ).unwrap()
  assert_eq(replayed.loaded_event_count(), 1)
  assert_eq(replayed.dataset_count(), 1)
}

///|
test "duplicate JobEvent is idempotent" {
  let event = sample_job_event().unwrap()
  let graph = @moonlineage.LineageGraph::new()
  graph.apply_openlineage_event(event)
  graph.apply_openlineage_event(event)
  assert_eq(graph.loaded_event_count(), 1)
  assert_eq(graph.source_events().length(), 1)
  assert_eq(graph.job_count(), 1)
  assert_eq(
    graph.downstream_datasets(@moonlineage.DatasetId::new("s3", "raw/orders")),
    [@moonlineage.DatasetId::new("s3", "curated/orders")],
  )
}

///|
test "static JobEvent exposes an unknown lifecycle without inventing a run" {
  let graph = @moonlineage.LineageGraph::new()
  graph.apply_openlineage_event(sample_job_event().unwrap())
  let job = @moonlineage.JobId::new("orders", "clean")
  let status = graph.job_status(job).unwrap()
  assert_eq(status.lifecycle_state, @moonlineage.Unknown)
  assert_eq(status.current_run_id, None)
  assert_eq(status.latest_event_time, None)
  assert_eq(status.latest_event_type, None)
  assert_eq(status.active_runs, 0)
  assert_eq(
    graph.job_status(@moonlineage.JobId::new("orders", "missing")),
    None,
  )
}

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
    "97777777-7777-4777-8777-777777777777",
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
test "leap-second timestamps sort before the following minute" {
  let before = @moonlineage.parse_event_time("2026-12-31T23:59:59Z")
  let leap = @moonlineage.parse_event_time("2026-12-31T23:59:60Z")
  let after = @moonlineage.parse_event_time("2027-01-01T00:00:00Z")
  assert_true(before < leap)
  assert_true(leap < after)
  let graph = @moonlineage.LineageGraph::new()
  let job = @moonlineage.JobId::new("check", "leap-second")
  ignore(
    graph.apply(
      @moonlineage.LineageEvent::new(
        "2027-01-01T00:00:00Z",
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
        "2026-12-31T23:59:60Z",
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
  assert_eq(status.latest_event_time, Some("2027-01-01T00:00:00Z"))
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
  match @moonlineage.validate_openlineage_python_time("2026-12-31T23:59:60Z") {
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
