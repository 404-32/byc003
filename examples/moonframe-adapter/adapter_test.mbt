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
  let logical_output = "\{root}/staged-logical.parquet"
  let staged_output = "\{root}/staged-physical.parquet"
  let staged_fd = @adapter.run_dataframe_adapter_staged(
    input, logical_output, staged_output, "11111111-2222-4333-8444-555555555556",
    "2026-12-13T22:57:00Z", "2026-12-13T22:58:00Z",
  )
  let staged = match staged_fd {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  assert_eq(staged.events[1].outputs[0].id.name(), logical_output)
  assert_true(@fs.exists(staged_output) catch { _ => false })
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

///|
async test "nullable key rows are removed and retained values survive Parquet" {
  let root = "_build/moonframe_adapter"
  @fs.mkdir(root, recursive=true, allow_existing=true)
  let input = "\{root}/nullable.csv"
  let output = "\{root}/nullable.parquet"
  @moonframe.write_csv(
    input,
    @moonframe.DataFrame::DataFrame([
      @moonframe.Series::from_scalars("order_id", [
        @moonframe.Scalar::String("A-1"),
        @moonframe.Scalar::Null,
        @moonframe.Scalar::String("A-3"),
        @moonframe.Scalar::String("A-4"),
      ]),
      @moonframe.Series::from_scalars("customer_id", [
        @moonframe.Scalar::Null,
        @moonframe.Scalar::String("c-2"),
        @moonframe.Scalar::Null,
        @moonframe.Scalar::String("c-4"),
      ]),
      @moonframe.Series::from_scalars("amount", [
        @moonframe.Scalar::Int(10L),
        @moonframe.Scalar::Int(20L),
        @moonframe.Scalar::Null,
        @moonframe.Scalar::Int(40L),
      ]),
      @moonframe.Series::from_strings("status", [
        "paid", "paid", "pending", "paid",
      ]),
    ]),
  )
  let result = @adapter.run_dataframe_adapter(
    input, output, "33333333-3333-4333-8333-333333333333", "2026-12-20T22:00:00Z",
    "2026-12-20T22:01:00Z",
  )
  let result = match result {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  assert_eq(result.input_rows, 4)
  assert_eq(result.output_rows, 2)
  let reopened = @moonframe.read_parquet(output)
  let rows = reopened.rows()
  assert_eq(rows.length(), 2)
  assert_eq(rows[0], [
    @moonframe.Scalar::String("A-1"),
    @moonframe.Scalar::Null,
    @moonframe.Scalar::Int(10L),
    @moonframe.Scalar::String("paid"),
  ])
  assert_eq(rows[1], [
    @moonframe.Scalar::String("A-4"),
    @moonframe.Scalar::String("c-4"),
    @moonframe.Scalar::Int(40L),
    @moonframe.Scalar::String("paid"),
  ])
}

///|
async test "library run rejects identical input and Parquet paths" {
  let root = "_build/moonframe_adapter"
  @fs.mkdir(root, recursive=true, allow_existing=true)
  let input = "\{root}/library-collision.csv"
  @moonframe.write_csv(
    input,
    @moonframe.DataFrame::DataFrame([
      @moonframe.Series::from_strings("order_id", ["A-1"]),
      @moonframe.Series::from_strings("customer_id", ["c-1"]),
      @moonframe.Series::from_ints("amount", [10L]),
      @moonframe.Series::from_strings("status", ["paid"]),
    ]),
  )
  let before = @fs.read_binary(input)
  let result = @adapter.run_dataframe_adapter(
    input, input, "44444444-4444-4444-8444-444444444444", "2026-12-20T22:00:00Z",
    "2026-12-20T22:01:00Z",
  )
  match result {
    Ok(_) => fail("identical input and output paths must fail")
    Err(message) => assert_true(message.contains("must be distinct"))
  }
  assert_eq(@fs.read_binary(input), before)
}

///|
async test "adapter events do not share mutable schema containers" {
  let root = "_build/moonframe_adapter"
  @fs.mkdir(root, recursive=true, allow_existing=true)
  let input = "\{root}/detached-events.csv"
  let output = "\{root}/detached-events.parquet"
  @moonframe.write_csv(
    input,
    @moonframe.DataFrame::DataFrame([
      @moonframe.Series::from_strings("order_id", ["A-1"]),
      @moonframe.Series::from_strings("customer_id", ["c-1"]),
      @moonframe.Series::from_ints("amount", [10L]),
      @moonframe.Series::from_strings("status", ["paid"]),
    ]),
  )
  let result = @adapter.run_dataframe_adapter(
    input, output, "55555555-5555-4555-8555-555555555555", "2026-12-20T22:00:00Z",
    "2026-12-20T22:01:00Z",
  )
  let result = match result {
    Ok(value) => value
    Err(message) => {
      fail(message)
      return
    }
  }
  assert_eq(result.events.length(), 2)
  let complete = result.events[1]
  let input_fields = complete.inputs[0].schema.length()
  let output_fields = complete.outputs[0].schema.length()
  assert_true(input_fields > 0 && output_fields > 0)
  result.events[0].inputs[0].schema.clear()
  result.events[0].inputs.clear()
  assert_eq(complete.inputs.length(), 1)
  assert_eq(complete.inputs[0].schema.length(), input_fields)
  assert_eq(complete.outputs[0].schema.length(), output_fields)
}

///|
async test "library run validates Parquet destination before reading CSV" {
  let root = "_build/moonframe_adapter"
  @fs.mkdir(root, recursive=true, allow_existing=true)
  let missing_input = "\{root}/destination-preflight-missing.csv"
  let missing_parent_output = "\{root}/definitely-missing-output-parent/out.parquet"
  let result = @adapter.run_dataframe_adapter(
    missing_input, missing_parent_output, "66666666-6666-4666-8666-666666666666",
    "2026-12-20T22:00:00Z", "2026-12-20T22:01:00Z",
  )
  match result {
    Ok(_) => fail("missing Parquet parent must fail before CSV I/O")
    Err(message) => assert_true(message.contains("parent directory"))
  }
  let directory_output = "\{root}/destination-is-directory.parquet"
  @fs.mkdir(directory_output, recursive=true, allow_existing=true)
  let result = @adapter.run_dataframe_adapter(
    missing_input, directory_output, "66666666-6666-4666-8666-666666666666", "2026-12-20T22:00:00Z",
    "2026-12-20T22:01:00Z",
  )
  match result {
    Ok(_) => fail("directory Parquet destination must fail before CSV I/O")
    Err(message) => assert_true(message.contains("regular file"))
  }
}

///|
async test "run metadata orders leap seconds before the next minute" {
  let invalid = @adapter.validate_run_metadata(
    "77777777-7777-4777-8777-777777777777", "2017-01-01T00:00:00Z", "2016-12-31T23:59:60Z",
  )
  match invalid {
    Ok(_) => fail("a completion at :60 must precede a start at the next minute")
    Err(message) => assert_true(message.contains("precedes start time"))
  }
  let valid = @adapter.validate_run_metadata(
    "77777777-7777-4777-8777-777777777777", "2016-12-31T23:59:60Z", "2017-01-01T00:00:00Z",
  )
  assert_true(valid is Ok(_))
  let future = @adapter.validate_run_metadata(
    "77777777-7777-4777-8777-777777777777", "2026-12-01T12:34:60Z", "2026-12-01T12:35:00Z",
  )
  match future {
    Ok(_) => fail("a non-leap date must not accept second 60")
    Err(message) => assert_true(message.contains("invalid run metadata"))
  }
}

///|
async test "run metadata orders leap seconds after the previous second" {
  let valid = @adapter.validate_run_metadata(
    "77777777-7777-4777-8777-777777777778", "2016-12-31T23:59:59Z", "2016-12-31T23:59:60Z",
  )
  assert_true(valid is Ok(_))
  let reversed = @adapter.validate_run_metadata(
    "77777777-7777-4777-8777-777777777779", "2016-12-31T23:59:60Z", "2016-12-31T23:59:59Z",
  )
  match reversed {
    Ok(_) => fail("a completion at :59 must precede a start at :60")
    Err(message) => assert_true(message.contains("precedes start time"))
  }
}

///|
async test "library run rejects non-regular and missing inputs before output" {
  let root = "_build/moonframe_adapter"
  @fs.mkdir(root, recursive=true, allow_existing=true)
  let directory_input = "\{root}/library-directory-input"
  @fs.mkdir(directory_input, recursive=true, allow_existing=true)
  let directory_output = "\{root}/library-directory-output.parquet"
  @fs.remove(directory_output, allow_missing=true) catch {
    _ => ()
  }
  let result = @adapter.run_dataframe_adapter(
    directory_input, directory_output, "88888888-8888-4888-8888-888888888888", "2026-12-22T22:00:00Z",
    "2026-12-22T22:01:00Z",
  )
  match result {
    Ok(_) => fail("directory input must fail before output creation")
    Err(message) =>
      assert_true(
        message.contains("regular file") ||
        message.contains("cannot read input"),
      )
  }
  assert_false(@fs.exists(directory_output) catch { _ => true })

  let missing_output = "\{root}/library-missing-input-output.parquet"
  @fs.remove(missing_output, allow_missing=true) catch {
    _ => ()
  }
  let result = @adapter.run_dataframe_adapter(
    "\{root}/does-not-exist-for-library.csv",
    missing_output,
    "88888888-8888-4888-8888-888888888888",
    "2026-12-22T22:00:00Z",
    "2026-12-22T22:01:00Z",
  )
  match result {
    Ok(_) => fail("missing input must fail before output creation")
    Err(message) => assert_true(message.contains("cannot read input"))
  }
  assert_false(@fs.exists(missing_output) catch { _ => true })
}

///|
async test "direct adapter replaces an existing read-only Parquet output" {
  let root = "_build/moonframe_adapter"
  let directory = "\{root}/readonly-direct"
  @fs.mkdir(directory, recursive=true, allow_existing=true)
  let input = "\{directory}/orders.csv"
  let output = "\{directory}/orders.parquet"
  @fs.remove(output, allow_missing=true) catch {
    _ => ()
  }
  @moonframe.write_csv(
    input,
    @moonframe.DataFrame::DataFrame([
      @moonframe.Series::from_strings("order_id", ["A", "B"]),
      @moonframe.Series::from_strings("customer_id", ["c1", "c2"]),
      @moonframe.Series::from_ints("amount", [10, 20]),
      @moonframe.Series::from_strings("status", ["paid", "paid"]),
    ]),
  )
  @fs.write_text(output, "old-readonly-parquet")
  if @path.sep == '\\' {
    ignore(
      @process.run(
        "attrib.exe",
        ["+R", output],
        stdout=@process.ProcessOutput::Discard,
        stderr=@process.ProcessOutput::Discard,
        no_console_window=true,
      ),
    )
  } else {
    @fs.chmod(output, 0o444) catch {
      _ => ()
    }
  }
  let result = @adapter.run_dataframe_adapter(
    input, output, "99999999-9999-4999-8999-999999999999", "2026-12-25T22:00:00Z",
    "2026-12-25T22:01:00Z",
  )
  match result {
    Ok(value) => assert_eq(value.output_rows, 2)
    Err(message) => fail("read-only direct output was not replaced: \{message}")
  }
  assert_true(@fs.exists(output) catch { _ => false })
  let entries = @fs.opendir(directory) catch {
    error => {
      fail("cannot inspect read-only replacement directory: \{error}")
      return
    }
  }
  defer entries.close()
  let mut leftovers = 0
  while true {
    match entries.next(include_hidden=true) {
      Some(entry) =>
        if entry.name.has_prefix(".moonlineage-parquet-") {
          leftovers += 1
        }
      None => break
    }
  }
  assert_eq(leftovers, 0)
}
