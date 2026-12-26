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
test "column lineage rejects unsupported non-ASCII and reserved identifiers" {
  let sql =
    #|SELECT naïve FROM orders
  match @moonlineage.parse_column_lineage_sql(sql) {
    Ok(_) => fail("expected non-ASCII identifier to fail")
    Err(message) => assert_true(message.contains("unsupported SQL character"))
  }
  for
    reserved in [
      "SELECT a.id FROM select AS a", "SELECT a.from FROM orders AS a", "SELECT where.id FROM orders AS where",
      "SELECT a.check FROM orders AS a", "SELECT a.id FROM constraint AS a", "SELECT schema.id FROM orders AS schema",
      "SELECT leading FROM orders", "SELECT trailing FROM orders", "SELECT lateral FROM orders",
      "SELECT only FROM orders", "SELECT tablesample FROM orders", "SELECT variadic FROM orders",
      "SELECT current_catalog FROM orders",
    ] {
    match @moonlineage.parse_column_lineage_sql(reserved) {
      Ok(_) => fail("expected reserved identifier to fail")
      Err(message) => assert_true(message.contains("reserved SQL keyword"))
    }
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
