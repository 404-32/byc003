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
fn run_inner(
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
  @moonframe.write_parquet(curated, output_path)

  let reopened = @moonframe.read_parquet(output_path)
  if reopened.nrows() != curated.nrows() || reopened.ncols() != curated.ncols() {
    raise @types.InvalidOperation(
      "Parquet round-trip changed the DataFrame shape",
    )
  }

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
pub fn run_dataframe_adapter(
  input_path : String,
  output_path : String,
  run_id : String,
  start_time : String,
  complete_time : String,
) -> Result[AdapterResult, String] {
  Ok(
    run_inner(input_path, output_path, run_id, start_time, complete_time) catch {
      error => return Err(error.to_string())
    },
  )
}
