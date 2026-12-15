///|
async test "CSV to Parquet emits complete lineage with schema facets" {
  let root = "_build/moonframe_adapter"
  @fs.mkdir(root, recursive=true, allow_existing=true)
  let input = "\{root}/orders.csv"
  let output = "\{root}/orders.parquet"
  @moonframe.write_csv(
    input,
    @moonframe.DataFrame::DataFrame([
      @moonframe.Series::from_strings("order_id", ["A", "B", "C"]),
      @moonframe.Series::from_strings("customer_id", ["c1", "c2", "c1"]),
      @moonframe.Series::from_ints("amount", [10, 20, 30]),
      @moonframe.Series::from_strings("status", ["paid", "paid", "paid"]),
    ]),
  )
  let result = @adapter.run_dataframe_adapter(
    input, output, "11111111-2222-4333-8444-555555555555", "2026-12-13T22:55:00Z",
    "2026-12-13T22:56:00Z",
  )
  let result = match result {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  assert_eq(result.events.length(), 2)
  assert_eq(result.input_rows, 3)
  assert_eq(result.output_rows, 3)
  assert_eq(result.output_columns, [
    "order_id", "customer_id", "amount", "status",
  ])
  let graph = @moonlineage.LineageGraph::new()
  for event in result.events {
    ignore(graph.apply(event))
  }
  let status = graph
    .job_status(@moonlineage.JobId::new("moonframe", "csv_to_parquet"))
    .unwrap()
  assert_eq(status.lifecycle_state, @moonlineage.Succeeded)
  assert_eq(status.active_runs, 0)
  let json = @json.parse(@moonlineage.encode_run_event_text(result.events[1]))
  assert_true(json.stringify().contains("SchemaDatasetFacet"))
}

///|
async test "missing projected column fails without emitting lineage" {
  @fs.mkdir("_build/moonframe_adapter", recursive=true, allow_existing=true)
  let input = "_build/moonframe_adapter/missing.csv"
  @moonframe.write_csv(
    input,
    @moonframe.DataFrame::DataFrame([
      @moonframe.Series::from_strings("order_id", ["A"]),
      @moonframe.Series::from_ints("amount", [10]),
    ]),
  )
  let result = @adapter.run_dataframe_adapter(
    input, "_build/moonframe_adapter/missing.parquet", "22222222-2222-4222-8222-222222222222",
    "2026-12-13T22:55:00Z", "2026-12-13T22:56:00Z",
  )
  match result {
    Ok(_) => fail("expected missing column to fail")
    Err(message) => assert_true(message.contains("customer_id"))
  }
}

///|
async test "invalid run metadata fails before reading the CSV" {
  @fs.mkdir("_build/moonframe_adapter", recursive=true, allow_existing=true)
  let output = "_build/moonframe_adapter/invalid-metadata.parquet"
  @fs.remove(output, allow_missing=true) catch {
    _ => ()
  }
  let result = @adapter.run_dataframe_adapter(
    "_build/moonframe_adapter/does-not-exist.csv", output, "not-a-uuid", "2026-12-15T02:00:00Z",
    "2026-12-15T03:00:00Z",
  )
  match result {
    Ok(_) => fail("expected invalid run metadata to fail")
    Err(message) => assert_true(message.contains("runId"))
  }
  @fs.remove(output, allow_missing=true) catch {
    _ => ()
  }
}
