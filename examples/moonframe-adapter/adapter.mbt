///|
pub const ADAPTER_SCHEMA = "moonlineage.moonframe-adapter.v1"

///|
pub struct AdapterResult {
  events : Array[@moonlineage.LineageEvent]
  input_rows : Int32
  output_rows : Int32
  output_columns : Array[String]
}

///|
fn dataframe_schema(
  frame : @moonframe.DataFrame,
) -> Array[@moonlineage.SchemaField] {
  let fields = []
  for field in frame.schema().fields() {
    fields.push(
      @moonlineage.SchemaField::from_openlineage(
        field.name(),
        field.dtype().to_string(),
        Some(field.nullable()),
      ),
    )
  }
  fields
}

///|
/// Validate run identity and timestamps before the adapter reads or writes data.
pub fn validate_run_metadata(
  run_id : String,
  start_time : String,
  complete_time : String,
) -> Result[Unit, String] {
  let job = @moonlineage.JobId::new("moonframe", "csv_to_parquet")
  let producer = "https://github.com/404-32/byc003"
  let events = [
    @moonlineage.LineageEvent::new(
      start_time,
      producer,
      @moonlineage.Start,
      run_id,
      job,
      [],
      [],
    ),
    @moonlineage.LineageEvent::new(
      complete_time,
      producer,
      @moonlineage.Complete,
      run_id,
      job,
      [],
      [],
    ),
  ]
  for event in events {
    match
      @moonlineage.decode_run_event_text(
        @moonlineage.encode_run_event_text(event),
      ) {
      Ok(_) => ()
      Err(message) => return Err("invalid run metadata: \{message}")
    }
  }
  if @moonlineage.parse_event_time(start_time) >
    @moonlineage.parse_event_time(complete_time) {
    return Err("invalid run metadata: complete time precedes start time")
  }
  Ok(())
}

///|
fn parquet_temp_path(path : String) -> String {
  let mut suffix = @env.now().to_string()
  match @env.rand(8) {
    Some(bytes) => {
      suffix = ""
      for byte in bytes {
        suffix += byte.to_hex()
      }
    }
    None => ()
  }
  let raw = @path.Path(path)
  let parent = raw.dirname().to_string()
  @path.Path(parent)
  .join(@path.Path(".moonlineage-parquet-\{suffix}.tmp"))
  .to_string()
}

///|
async fn write_parquet_atomic(
  curated : @moonframe.DataFrame,
  output_path : String,
) -> @moonframe.DataFrame raise @moonframe.DataError {
  let temporary = parquet_temp_path(output_path)
  let placeholder = @fs.create(temporary, allow_existing=false) catch {
    error =>
      raise @types.InvalidOperation(
        "cannot reserve temporary Parquet output: \{error}",
      )
  }
  placeholder.close()
  errdefer (@fs.remove(temporary, allow_missing=true) catch { _ => () })
  @moonframe.write_parquet(curated, temporary)
  let reopened = @moonframe.read_parquet(temporary)
  if reopened.nrows() != curated.nrows() || reopened.ncols() != curated.ncols() {
    raise @types.InvalidOperation(
      "Parquet round-trip changed the DataFrame shape",
    )
  }
  @fs.rename(temporary, output_path, replace=true) catch {
    error =>
      raise @types.InvalidOperation(
        "cannot publish Parquet output atomically: \{error}",
      )
  }
  reopened
}

///|
async fn run_inner(
  input_path : String,
  output_path : String,
  run_id : String,
  start_time : String,
  complete_time : String,
) -> AdapterResult raise @moonframe.DataError {
  let raw = @moonframe.read_csv(input_path)
  let curated = raw
    .drop_nulls(subset=[@moonframe.col("order_id"), @moonframe.col("amount")])
    .select(@moonframe.cols(["order_id", "customer_id", "amount", "status"]))
  let reopened = write_parquet_atomic(curated, output_path)

  let input_id = @moonlineage.DatasetId::new("file", input_path)
  let output_id = @moonlineage.DatasetId::new("file", output_path)
  let inputs = [
    @moonlineage.DatasetRef::with_schema(input_id, dataframe_schema(raw)),
  ]
  let outputs = [
    @moonlineage.DatasetRef::with_schema(output_id, dataframe_schema(reopened)),
  ]
  let job = @moonlineage.JobId::new("moonframe", "csv_to_parquet")
  let events = [
    @moonlineage.LineageEvent::new(
      start_time,
      "https://github.com/404-32/byc003",
      @moonlineage.Start,
      run_id,
      job,
      inputs,
      [],
    ),
    @moonlineage.LineageEvent::new(
      complete_time,
      "https://github.com/404-32/byc003",
      @moonlineage.Complete,
      run_id,
      job,
      inputs,
      outputs,
    ),
  ]
  {
    events,
    input_rows: raw.nrows(),
    output_rows: reopened.nrows(),
    output_columns: reopened.columns(),
  }
}

///|
pub async fn run_dataframe_adapter(
  input_path : String,
  output_path : String,
  run_id : String,
  start_time : String,
  complete_time : String,
) -> Result[AdapterResult, String] {
  match validate_run_metadata(run_id, start_time, complete_time) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  Ok(
    run_inner(input_path, output_path, run_id, start_time, complete_time) catch {
      error => return Err(error.to_string())
    },
  )
}
