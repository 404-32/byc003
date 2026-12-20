///|
const MAX_INPUT_BYTES : Int64 = 67_108_864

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
fn atomic_temp_path(path : String) -> String {
  let raw = @path.Path(path)
  let parent = raw.dirname().to_string()
  @path.Path(parent)
  .join(@path.Path(".moonlineage-tmp-\{random_suffix()}"))
  .to_string()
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
fn normalize_path_case(value : String) -> String {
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
async fn path_identity(path : String) -> String {
  let real = @fs.realpath(path) catch {
    _ => {
      let raw = @path.Path(path)
      let parent_real = @fs.realpath(raw.dirname().to_string()) catch {
        _ => {
          let resolved = raw.resolve() catch { _ => raw.normalize() }
          return normalize_path_case(resolved.to_string())
        }
      }
      return normalize_path_case(
        @path.Path(parent_real)
        .join(@path.Path(raw.basename().to_owned()))
        .to_string(),
      )
    }
  }
  normalize_path_case(real)
}

///|
async fn same_path(left : String, right : String) -> Bool {
  if left == right {
    return true
  }
  if path_identity(left) == path_identity(right) {
    return true
  }
  let left_exists = @fs.exists(left) catch { _ => true }
  let right_exists = @fs.exists(right) catch { _ => true }
  if left_exists || right_exists {
    return false
  }
  os_case_alias_probe(left, right)
}

///|
async fn os_case_alias_probe(left : String, right : String) -> Bool {
  let left_raw = @path.Path(left).resolve() catch { _ => return false }
  let right_raw = @path.Path(right).resolve() catch { _ => return false }
  let left_parent = @fs.realpath(left_raw.dirname().to_string()) catch {
    _ => return false
  }
  let right_parent = @fs.realpath(right_raw.dirname().to_string()) catch {
    _ => return false
  }
  if normalize_path_case(left_parent) != normalize_path_case(right_parent) {
    return false
  }
  let probe = @path.Path(left_parent)
    .join(@path.Path(".moonlineage-alias-\{random_suffix()}"))
    .to_string()
  let mut probe_ready = true
  @fs.mkdir(probe, recursive=false, allow_existing=false) catch {
    _ => probe_ready = false
  }
  if !probe_ready {
    // A near-limit valid destination may not fit an extra probe component.
    // Reserve that otherwise-nonexistent destination itself for an instant.
    let placeholder = @fs.create(left, allow_existing=false) catch {
      _ => return false
    }
    placeholder.close()
    let aliases = @fs.exists(right) catch { _ => false }
    @fs.remove(left, allow_missing=true) catch {
      _ => ()
    }
    return aliases
  }
  let left_probe = @path.Path(probe)
    .join(@path.Path(left_raw.basename().to_owned()))
    .to_string()
  let placeholder = @fs.create(left_probe, allow_existing=false) catch {
    _ => {
      @fs.remove(probe, recursive=true, allow_missing=true) catch {
        _ => ()
      }
      return false
    }
  }
  placeholder.close()
  let right_probe = @path.Path(probe)
    .join(@path.Path(right_raw.basename().to_owned()))
    .to_string()
  let aliases = @fs.exists(right_probe) catch { _ => false }
  @fs.remove(probe, recursive=true, allow_missing=true) catch {
    _ => ()
  }
  aliases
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
  if args.length() != 4 && args.length() != 7 {
    eprintln(
      "usage: moon run cmd/main -- <input.csv> <output.parquet> <events.ndjson> [run-id start-time complete-time]",
    )
    @env.exit(2)
  }
  let input_is_output = same_path(args[1], args[2])
  let input_is_events = same_path(args[1], args[3])
  let output_is_events = same_path(args[2], args[3])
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
      eprintln("adapter failed: \{diagnostic_label(message)}")
      @env.exit(2)
    }
  }
  let mut lines = ""
  for event in result.events {
    lines = lines + @moonlineage.encode_run_event_text(event) + "\n"
  }
  write_text_atomic(args[3], lines) catch {
    error => {
      eprintln(
        "adapter failed: cannot write event output: \{diagnostic_label(error.to_string())}",
      )
      @env.exit(2)
    }
  }
  println(
    "adapter: \{result.input_rows} input rows, \{result.output_rows} output rows, \{result.output_columns.length()} columns",
  )
}
