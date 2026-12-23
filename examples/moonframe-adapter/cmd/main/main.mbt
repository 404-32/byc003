///|
const MAX_INPUT_BYTES : Int64 = 67_108_864

///|
const ATOMIC_TEMP_ALPHABET : String = "0123456789abcdefghijklmnopqrstuvwxyz"

///|
fn random_suffix() -> String {
  let mut suffix = @env.now().to_string()
  match @env.rand(8) {
    Some(bytes) =>
      for byte in bytes {
        suffix = suffix + byte.to_hex()
      }
    None => ()
  }
  suffix
}

///|
fn normalize_temp_case(value : String) -> String {
  if @path.sep != '\\' {
    return value
  }
  let lowered = StringBuilder()
  for char in value {
    lowered.write_char(char.to_ascii_lowercase())
  }
  lowered.to_string()
}

///|
fn atomic_short_basename(attempt : Int32, width : Int32) -> String {
  let digits : Array[Int32] = []
  let mut index = 0
  while index < width {
    digits.push(0)
    index += 1
  }
  let mut value = attempt
  let mut position = width - 1
  while position >= 0 {
    digits[position] = value % 36
    value /= 36
    position -= 1
  }
  let result = StringBuilder()
  for digit in digits {
    result.write_char(ATOMIC_TEMP_ALPHABET.code_unit_at(digit).unsafe_to_char())
  }
  result.to_string()
}

///|
fn atomic_temp_path(path : String, attempt : Int32) -> String {
  let raw = @path.Path(path)
  let parent = raw.dirname().to_string()
  let mut basename = ""
  let mut constrained = false
  if @path.sep == '\\' {
    let resolved = raw.resolve() catch { _ => raw }
    let resolved_parent = resolved.dirname().to_string()
    let available = 258 - resolved_parent.length()
    if available > 0 && available < 48 {
      let width = if available < 4 { available } else { 4 }
      basename = atomic_short_basename(attempt, width)
      constrained = true
    }
  }
  if !constrained {
    basename = ".moonlineage-tmp-\{random_suffix()}"
  }
  @path.Path(parent).join(@path.Path(basename)).to_string()
}

///|
async fn write_text_atomic(path : String, text : String) -> Unit {
  let output_name = @path.Path(path).basename().to_owned()
  let mut attempt = 0
  let mut temporary = ""
  let mut last_error = "no atomic staging path was available"
  let mut reserved_file : @fs.File? = None
  while attempt < 128 {
    let candidate = atomic_temp_path(path, attempt)
    let candidate_name = @path.Path(candidate).basename().to_owned()
    if normalize_temp_case(candidate_name) != normalize_temp_case(output_name) {
      let placeholder : Result[@fs.File, String] = Ok(
        @fs.create(candidate, allow_existing=false),
      ) catch {
        error => Err(error.to_string())
      }
      match placeholder {
        Ok(file) => {
          temporary = candidate
          reserved_file = Some(file)
          break
        }
        Err(message) => last_error = message
      }
    }
    attempt += 1
  }
  if temporary.is_empty() {
    raise Failure::Failure(
      "cannot reserve temporary event output for \{path}: \{last_error}",
    )
  }
  let file = reserved_file.unwrap()
  let mut file_closed = false
  errdefer {
    if !file_closed {
      file.close()
    }
    @fs.remove(temporary, allow_missing=true) catch {
      _ => ()
    }
  }
  file.text.write_string(text) catch {
    _ =>
      raise Failure::Failure("cannot write temporary event output for \{path}")
  }
  file.sync(only_data=false) catch {
    _ =>
      raise Failure::Failure("cannot sync temporary event output for \{path}")
  }
  file.close()
  file_closed = true
  @fs.rename(temporary, path, replace=true)
}

///|
fn diagnostic_needs_escape(code : Int32) -> Bool {
  code < 32 ||
  (code >= 127 && code <= 159) ||
  code == 1564 ||
  code == 8206 ||
  code == 8207 ||
  code == 8232 ||
  code == 8233 ||
  (code >= 8234 && code <= 8238) ||
  (code >= 8294 && code <= 8297)
}

///|
fn diagnostic_label(value : String) -> String {
  let output = StringBuilder()
  for char in value {
    let code = char.to_int()
    if diagnostic_needs_escape(code) {
      output.write("\\u{")
      let mut shift = 12
      while shift >= 0 {
        let nibble = (code >> shift) & 15
        let unit = if nibble < 10 { 48 + nibble } else { 87 + nibble }
        output.write_char(unit.unsafe_to_char())
        shift -= 4
      }
      output.write_char('}')
    } else {
      output.write_char(char)
    }
  }
  output.to_string()
}

///|
async fn validate_destination_path(
  label : String,
  path : String,
) -> Result[Unit, String] {
  let resolved = @path.Path(path).resolve() catch {
    _ => return Err("\{label} path cannot be resolved: \{path}")
  }
  let parent = resolved.dirname().to_string()
  let parent_kind = @fs.kind(parent) catch {
    _ => return Err("\{label} parent directory is unavailable: \{parent}")
  }
  if parent_kind != @fs.FileKind::Directory {
    return Err("\{label} parent is not a directory: \{parent}")
  }
  let existing_kind = @fs.kind(resolved.to_string()) catch {
    _ => return Ok(())
  }
  if existing_kind != @fs.FileKind::Regular {
    return Err("\{label} must be a regular file path: \{path}")
  }
  Ok(())
}

///|
async fn main {
  let args = @env.args()
  if args.length() == 3 && args[1] == "recover" {
    match recover_adapter_transaction(args[2]) {
      Ok(path) =>
        println("adapter transaction recovered: \{diagnostic_label(path)}")
      Err(message) => {
        eprintln("adapter recovery failed: \{diagnostic_label(message)}")
        @env.exit(2)
      }
    }
    return
  }
  if args.length() != 4 && args.length() != 7 {
    eprintln(
      "usage: moon run cmd/main -- <input.csv> <output.parquet> <events.ndjson> [run-id start-time complete-time]\n       moon run cmd/main -- recover <run-id>",
    )
    @env.exit(2)
  }
  let input_is_output = @adapter.paths_are_equivalent(args[1], args[2])
  let input_is_events = @adapter.paths_are_equivalent(args[1], args[3])
  let output_is_events = @adapter.paths_are_equivalent(args[2], args[3])
  if input_is_output || input_is_events || output_is_events {
    eprintln(
      "adapter failed: input, Parquet output, and event output paths must be distinct",
    )
    @env.exit(2)
  }
  for destination in [("Parquet output", args[2]), ("event output", args[3])] {
    match validate_destination_path(destination.0, destination.1) {
      Ok(_) => ()
      Err(message) => {
        eprintln("adapter failed: \{diagnostic_label(message)}")
        @env.exit(2)
      }
    }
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
      eprintln("adapter failed: \{diagnostic_label(message)}")
      @env.exit(2)
    }
  }
  let input_kind = @fs.kind(args[1]) catch {
    error => {
      eprintln(
        "adapter failed: cannot inspect input: \{diagnostic_label(error.to_string())}",
      )
      @env.exit(2)
    }
  }
  if input_kind != @fs.FileKind::Regular {
    eprintln("adapter failed: input must be a regular file")
    @env.exit(2)
  }
  let input_size = @fs.file_size(args[1]) catch {
    error => {
      eprintln(
        "adapter failed: cannot inspect input: \{diagnostic_label(error.to_string())}",
      )
      @env.exit(2)
    }
  }
  if input_size > MAX_INPUT_BYTES {
    eprintln(
      "adapter failed: input exceeds the 67108864-byte limit (actual: \{input_size} bytes)",
    )
    @env.exit(2)
  }
  let output_locks = match acquire_adapter_output_locks(args[2], args[3]) {
    Ok(value) => value
    Err(message) => {
      eprintln("adapter failed: \{diagnostic_label(message)}")
      @env.exit(2)
    }
  }
  defer close_adapter_output_locks(output_locks)
  let transaction = match
    prepare_adapter_transaction(run_id, args[2], args[3]) {
    Ok(value) => value
    Err(message) => {
      eprintln("adapter failed: \{diagnostic_label(message)}")
      @env.exit(2)
    }
  }
  let mut adapter_error = ""
  let result : @adapter.AdapterResult? = match
    @adapter.run_dataframe_adapter(
      args[1],
      args[2],
      run_id,
      start_time,
      complete_time,
    ) {
    Ok(value) => Some(value)
    Err(message) => {
      adapter_error = message
      None
    }
  }
  if result is None {
    match rollback_adapter_transaction(transaction) {
      Ok(_) =>
        eprintln(
          "adapter failed: \{diagnostic_label(adapter_error)}; previous outputs restored",
        )
      Err(rollback_error) =>
        eprintln(
          "adapter failed: \{diagnostic_label(adapter_error)}; rollback failed: \{diagnostic_label(rollback_error)}; run recover \{run_id}",
        )
    }
    @env.exit(2)
  }
  let result = result.unwrap()
  let mut lines = ""
  for event in result.events {
    lines = lines + @moonlineage.encode_run_event_text(event) + "\n"
  }
  let mut event_write_failed = false
  let mut event_write_error = ""
  write_text_atomic(args[3], lines) catch {
    error => {
      event_write_failed = true
      event_write_error = error.to_string()
    }
  }
  if event_write_failed {
    match rollback_adapter_transaction(transaction) {
      Ok(_) =>
        eprintln(
          "adapter failed: cannot write event output: \{diagnostic_label(event_write_error)}; previous outputs restored",
        )
      Err(rollback_error) =>
        eprintln(
          "adapter failed: cannot write event output: \{diagnostic_label(event_write_error)}; rollback failed: \{diagnostic_label(rollback_error)}; run recover \{run_id}",
        )
    }
    @env.exit(2)
  }
  match commit_adapter_transaction(transaction) {
    Ok(_) => ()
    Err(message) => {
      match rollback_adapter_transaction(transaction) {
        Ok(_) =>
          eprintln(
            "adapter failed: cannot finalize transaction: \{diagnostic_label(message)}; previous outputs restored",
          )
        Err(rollback_error) =>
          eprintln(
            "adapter failed: cannot finalize transaction: \{diagnostic_label(message)}; rollback failed: \{diagnostic_label(rollback_error)}; run recover \{run_id}",
          )
      }
      @env.exit(2)
    }
  }
  println(
    "adapter: \{result.input_rows} input rows, \{result.output_rows} output rows, \{result.output_columns.length()} columns",
  )
}
