///|
const MAX_INPUT_BYTES : Int64 = 67_108_864

///|
fn atomic_temp_path(path : String) -> String {
  let mut suffix = @env.now().to_string()
  match @env.rand(8) {
    Some(bytes) =>
      for byte in bytes {
        suffix = suffix + byte.to_hex()
      }
    None => ()
  }
  "\{path}.tmp.\{suffix}"
}

///|
async fn write_text_atomic(path : String, text : String) -> Unit {
  let temporary = atomic_temp_path(path)
  let placeholder = @fs.create(temporary, allow_existing=false)
  placeholder.close()
  errdefer (@fs.remove(temporary, allow_missing=true) catch { _ => () })
  @fs.write_text(temporary, text, sync=@fs.Full)
  @fs.rename(temporary, path, replace=true)
}

///|
async fn same_existing_path(left : String, right : String) -> Bool {
  if left == right {
    return true
  }
  let left_real = @fs.realpath(left) catch { _ => return false }
  let right_real = @fs.realpath(right) catch { _ => return false }
  left_real == right_real
}

///|
async fn main {
  let args = @env.args()
  if args.length() != 4 && args.length() != 7 {
    eprintln(
      "usage: moon run cmd/main -- <input.csv> <output.parquet> <events.ndjson> [run-id start-time complete-time]",
    )
    @env.exit(2)
  }
  let input_is_output = same_existing_path(args[1], args[2])
  let input_is_events = same_existing_path(args[1], args[3])
  let output_is_events = same_existing_path(args[2], args[3])
  if input_is_output || input_is_events || output_is_events {
    eprintln(
      "adapter failed: input, Parquet output, and event output paths must be distinct",
    )
    @env.exit(2)
  }
  let run_id = if args.length() == 7 {
    args[4]
  } else {
    "11111111-2222-4333-8444-555555555555"
  }
  let start_time = if args.length() == 7 {
    args[5]
  } else {
    "2026-12-13T22:55:00Z"
  }
  let complete_time = if args.length() == 7 {
    args[6]
  } else {
    "2026-12-13T22:56:00Z"
  }
  match @adapter.validate_run_metadata(run_id, start_time, complete_time) {
    Ok(_) => ()
    Err(message) => {
      eprintln("adapter failed: \{message}")
      @env.exit(2)
    }
  }
  let input_kind = @fs.kind(args[1]) catch {
    error => {
      eprintln("adapter failed: cannot inspect input: \{error}")
      @env.exit(2)
    }
  }
  if input_kind != @fs.FileKind::Regular {
    eprintln("adapter failed: input must be a regular file")
    @env.exit(2)
  }
  let input_size = @fs.file_size(args[1]) catch {
    error => {
      eprintln("adapter failed: cannot inspect input: \{error}")
      @env.exit(2)
    }
  }
  if input_size > MAX_INPUT_BYTES {
    eprintln(
      "adapter failed: input exceeds the 67108864-byte limit (actual: \{input_size} bytes)",
    )
    @env.exit(2)
  }
  let result = match
    @adapter.run_dataframe_adapter(
      args[1],
      args[2],
      run_id,
      start_time,
      complete_time,
    ) {
    Ok(value) => value
    Err(message) => {
      eprintln("adapter failed: \{message}")
      @env.exit(2)
    }
  }
  let mut lines = ""
  for event in result.events {
    lines = lines + @moonlineage.encode_run_event_text(event) + "\n"
  }
  write_text_atomic(args[3], lines)
  println(
    "adapter: \{result.input_rows} input rows, \{result.output_rows} output rows, \{result.output_columns.length()} columns",
  )
}
