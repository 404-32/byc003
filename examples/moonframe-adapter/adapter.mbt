///|
pub const ADAPTER_SCHEMA = "moonlineage.moonframe-adapter.v1"

///|
const ADAPTER_MAX_INPUT_BYTES : Int64 = 67_108_864

///|
pub struct AdapterResult {
  events : Array[@moonlineage.LineageEvent]
  input_rows : Int32
  output_rows : Int32
  output_columns : Array[String]
}

///|
fn random_suffix() -> String {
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
  suffix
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
/// Compare two paths using real path identity and, when both targets do not yet
/// exist, the host filesystem's actual case and normalization behavior.
pub async fn paths_are_equivalent(left : String, right : String) -> Bool {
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
async fn validate_parquet_destination(
  output_path : String,
) -> Result[Unit, String] {
  let resolved = @path.Path(output_path).resolve() catch {
    _ => return Err("Parquet output path cannot be resolved: \{output_path}")
  }
  let parent = resolved.dirname().to_string()
  let parent_kind = @fs.kind(parent) catch {
    _ => return Err("Parquet output parent directory is unavailable: \{parent}")
  }
  if parent_kind != @fs.FileKind::Directory {
    return Err("Parquet output parent is not a directory: \{parent}")
  }
  let existing_kind = @fs.kind(resolved.to_string()) catch {
    _ => return Ok(())
  }
  if existing_kind != @fs.FileKind::Regular {
    return Err("Parquet output must be a regular file path: \{output_path}")
  }
  Ok(())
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
fn decode_adapter_text(bytes : Bytes) -> Result[String, String] {
  let decoded = if bytes.length() >= 2 &&
    bytes[0] == b'\x1f' &&
    bytes[1] == b'\x8b' {
    @gzip.decompress(bytes, max_output_bytes=ADAPTER_MAX_INPUT_BYTES.to_int()) catch {
      _ =>
        return Err(
          "cannot read input: invalid gzip stream or decompressed size exceeds the 67108864-byte limit",
        )
    }
  } else {
    bytes
  }
  let text = @utf8.decode(decoded) catch {
    _ => return Err("cannot read input: MalformedText")
  }
  Ok(text)
}

///|
fn adapter_event_time(value : StringView) -> @moonlineage.EventTimeKey {
  let key = @moonlineage.parse_event_time(value)
  let units = value.code_units()
  let is_leap_second = units.length() >= 20 &&
    units[17].to_int() == 54 &&
    units[18].to_int() == 48
  if !is_leap_second {
    return key
  }
  match key {
    // Older published parsers count :60 as the next minute without a
    // sub-second leap offset; current versions already encode the 1s offset.
    // Normalize only the legacy representation so both remain ordered
    // between :59 and the following minute.
    @moonlineage.Instant(seconds, nanos) =>
      if nanos < 1_000_000_000 {
        @moonlineage.Instant(seconds - 1L, nanos + 1_000_000_000)
      } else {
        @moonlineage.Instant(seconds, nanos)
      }
    @moonlineage.Invalid => @moonlineage.Invalid
  }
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
  if adapter_event_time(start_time) > adapter_event_time(complete_time) {
    return Err("invalid run metadata: complete time precedes start time")
  }
  Ok(())
}

///|
const ATOMIC_TEMP_ALPHABET : String = "0123456789abcdefghijklmnopqrstuvwxyz"

///|
fn parquet_short_basename(attempt : Int32, width : Int32) -> String {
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
fn parquet_temp_path(path : String, attempt : Int32) -> String {
  let raw = @path.Path(path)
  let parent = raw.dirname().to_string()
  let mut basename = ""
  let mut constrained = false
  if @path.sep == '\\' {
    let resolved = raw.resolve() catch { _ => raw }
    let resolved_parent = resolved.dirname().to_string()
    let available = 258 - resolved_parent.length()
    if available > 0 && available < 64 {
      let width = if available < 4 { available } else { 4 }
      basename = parquet_short_basename(attempt, width)
      constrained = true
    }
  }
  if !constrained {
    basename = ".moonlineage-parquet-\{random_suffix()}.tmp"
  }
  @path.Path(parent).join(@path.Path(basename)).to_string()
}

///|
async fn remove_parquet_replace_backup(path : String) -> Result[Unit, String] {
  if @path.sep == '\\' {
    let exists = @fs.exists(path) catch { _ => false }
    if exists {
      ignore(
        @process.run(
          "attrib.exe",
          ["-R", path],
          stdout=@process.ProcessOutput::Discard,
          stderr=@process.ProcessOutput::Discard,
          no_console_window=true,
        ),
      )
    }
  }
  @fs.remove(path, allow_missing=true) catch {
    error => return Err(error.to_string())
  }
  Ok(())
}

///|
async fn choose_parquet_replacement_backup(
  output_path : String,
  staging : String,
) -> Result[String, String] {
  let mut attempt = 0
  while attempt < 128 {
    let candidate = parquet_temp_path(output_path, attempt)
    let key = normalize_path_case(candidate)
    if key != normalize_path_case(output_path) &&
      key != normalize_path_case(staging) {
      let exists = @fs.exists(candidate) catch { _ => true }
      if !exists {
        return Ok(candidate)
      }
    }
    attempt += 1
  }
  Err("no Parquet replacement backup path was available")
}

///|
async fn reserve_parquet_placeholder(
  path : String,
) -> Bool raise @types.DataError {
  let placeholder = @fs.create(path, allow_existing=false) catch {
    error =>
      raise @types.InvalidOperation("cannot reserve temporary output: \{error}")
  }
  placeholder.close()
  true
}

///|
async fn write_parquet_atomic(
  curated : @moonframe.DataFrame,
  output_path : String,
) -> @moonframe.DataFrame raise @moonframe.DataError {
  let output_name = @path.Path(output_path).basename().to_owned()
  let mut attempt = 0
  let mut temporary = ""
  let mut last_error = "no atomic staging path was available"
  while attempt < 128 {
    let candidate = parquet_temp_path(output_path, attempt)
    let candidate_name = @path.Path(candidate).basename().to_owned()
    if normalize_path_case(candidate_name) != normalize_path_case(output_name) {
      let reserved = reserve_parquet_placeholder(candidate) catch {
        error => {
          last_error = error.to_string()
          false
        }
      }
      if reserved {
        temporary = candidate
        break
      }
    }
    attempt += 1
  }
  if temporary.is_empty() {
    raise @types.InvalidOperation(
      "cannot reserve temporary Parquet output: \{last_error}",
    )
  }
  errdefer (@fs.remove(temporary, allow_missing=true) catch { _ => () })
  @moonframe.write_parquet(curated, temporary)
  let reopened = @moonframe.read_parquet(temporary)
  if reopened.nrows() != curated.nrows() || reopened.ncols() != curated.ncols() {
    raise @types.InvalidOperation(
      "Parquet round-trip changed the DataFrame shape",
    )
  }
  let sync_file = @fs.open(temporary, mode=@fs.Mode::ReadWrite) catch {
    error =>
      raise @types.InvalidOperation(
        "cannot open Parquet staging file for sync: \{error}",
      )
  }
  sync_file.sync(only_data=false) catch {
    error => {
      sync_file.close()
      raise @types.InvalidOperation(
        "cannot sync Parquet staging file: \{error}",
      )
    }
  }
  sync_file.close()
  let published : Result[Unit, String] = Ok(
    @fs.rename(temporary, output_path, replace=true),
  ) catch {
    error => Err(error.to_string())
  }
  match published {
    Ok(_) => ()
    Err(initial_error) =>
      if @path.sep != '\\' {
        raise @types.InvalidOperation(
          "cannot publish Parquet output atomically: \{initial_error}",
        )
      } else {
        let existing_kind = @fs.kind(output_path) catch {
          error =>
            raise @types.InvalidOperation(
              "cannot inspect replace-blocked Parquet output: \{error}",
            )
        }
        if existing_kind != @fs.FileKind::Regular {
          raise @types.InvalidOperation(
            "cannot publish Parquet output atomically: \{initial_error}",
          )
        }
        let mut backup = ""
        let mut backup_error = ""
        let backup_result : Result[String, String] = choose_parquet_replacement_backup(
          output_path, temporary,
        ) catch {
          error => Err(error.to_string())
        }
        match backup_result {
          Ok(value) => backup = value
          Err(message) => backup_error = message
        }
        if !backup_error.is_empty() {
          raise @types.InvalidOperation(
            "cannot publish Parquet output atomically: \{initial_error}; \{backup_error}",
          )
        }
        @fs.rename(output_path, backup, replace=false) catch {
          error =>
            raise @types.InvalidOperation(
              "cannot publish Parquet output atomically: \{initial_error}; cannot move existing output: \{error}",
            )
        }
        let fallback_published : Result[Unit, String] = Ok(
          @fs.rename(temporary, output_path, replace=false),
        ) catch {
          error => Err(error.to_string())
        }
        match fallback_published {
          Ok(_) => ()
          Err(error) => {
            @fs.rename(backup, output_path, replace=false) catch {
              restore_error =>
                raise @types.InvalidOperation(
                  "cannot publish Parquet output: \{error}; cannot restore backup \{backup}: \{restore_error}",
                )
            }
            raise @types.InvalidOperation(
              "cannot publish Parquet output from replacement staging: \{error}",
            )
          }
        }
        let mut cleanup_error = ""
        let cleanup_result : Result[Unit, String] = remove_parquet_replace_backup(
          backup,
        ) catch {
          error => Err(error.to_string())
        }
        match cleanup_result {
          Ok(_) => ()
          Err(message) => cleanup_error = message
        }
        if !cleanup_error.is_empty() {
          let rolled_back : Result[Unit, String] = Ok(
            @fs.rename(output_path, temporary, replace=false),
          ) catch {
            error => Err(error.to_string())
          }
          match rolled_back {
            Ok(_) => {
              @fs.rename(backup, output_path, replace=false) catch {
                restore_error => {
                  @fs.rename(temporary, output_path, replace=false) catch {
                    _ => ()
                  }
                  raise @types.InvalidOperation(
                    "Parquet output was published but backup cleanup failed (\{cleanup_error}); restore failed (\{restore_error}); backup remains at \{backup}",
                  )
                }
              }
              @fs.remove(temporary, allow_missing=true) catch {
                _ => ()
              }
              raise @types.InvalidOperation(
                "Parquet replacement rolled back because backup cleanup failed: \{cleanup_error}",
              )
            }
            Err(error) =>
              raise @types.InvalidOperation(
                "Parquet output was published but backup cleanup failed (\{cleanup_error}) and rollback staging failed (\{error}); backup remains at \{backup}",
              )
          }
        }
      }
  }
  reopened
}

///|
async fn run_inner(
  raw : @moonframe.DataFrame,
  input_path : String,
  output_path : String,
  write_path : String,
  run_id : String,
  start_time : String,
  complete_time : String,
) -> AdapterResult raise @moonframe.DataError {
  let curated = raw
    .drop_nulls(subset=[@moonframe.col("order_id"), @moonframe.col("amount")])
    .select(@moonframe.cols(["order_id", "customer_id", "amount", "status"]))
  let reopened = write_parquet_atomic(curated, write_path)

  let input_id = @moonlineage.DatasetId::new("file", input_path)
  let output_id = @moonlineage.DatasetId::new("file", output_path)
  let start_inputs = [
    @moonlineage.DatasetRef::with_schema(input_id, dataframe_schema(raw)),
  ]
  let complete_inputs = [
    @moonlineage.DatasetRef::with_schema(input_id, dataframe_schema(raw)),
  ]
  let complete_outputs = [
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
      start_inputs,
      [],
    ),
    @moonlineage.LineageEvent::new(
      complete_time,
      "https://github.com/404-32/byc003",
      @moonlineage.Complete,
      run_id,
      job,
      complete_inputs,
      complete_outputs,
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
async fn read_stable_input(
  input_path : String,
) -> Result[@moonframe.DataFrame, String] {
  let initial_kind = @fs.kind(input_path) catch {
    error => return Err("cannot read input: \{error}")
  }
  if initial_kind != @fs.FileKind::Regular {
    return Err("input must be a regular file")
  }
  let initial_realpath = @fs.realpath(input_path) catch {
    error => return Err("cannot resolve input identity: \{error}")
  }
  let file = @fs.open(input_path, mode=@fs.Mode::ReadOnly) catch {
    error => return Err("cannot read input: \{error}")
  }
  defer file.close()
  if file.kind() != @fs.FileKind::Regular {
    return Err("input must be a regular file")
  }
  let opened_realpath = @fs.realpath(input_path) catch {
    _ => return Err("input changed while opening; retry with a stable file")
  }
  if normalize_path_case(opened_realpath) !=
    normalize_path_case(initial_realpath) {
    return Err("input changed while opening; retry with a stable file")
  }
  file.lock(@fs.Lock::Shared) catch {
    error => return Err("cannot lock input: \{error}")
  }
  let size = file.size() catch {
    error => return Err("cannot inspect input: \{error}")
  }
  if size > ADAPTER_MAX_INPUT_BYTES {
    return Err("input exceeds the 67108864-byte limit (actual: \{size} bytes)")
  }
  let before_mtime = file.mtime() catch {
    error => return Err("cannot inspect input: \{error}")
  }
  let path_size = @fs.file_size(input_path) catch {
    error => return Err("cannot inspect input path: \{error}")
  }
  let path_mtime = @fs.mtime(input_path) catch {
    error => return Err("cannot inspect input path: \{error}")
  }
  if path_size != size || path_mtime != before_mtime {
    return Err("input path identity changed before reading")
  }
  let bytes = file.read_exactly(size.to_int()) catch {
    _ => return Err("cannot read input")
  }
  let text = match decode_adapter_text(bytes) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let after_size = file.size() catch {
    error => return Err("cannot inspect input: \{error}")
  }
  let after_mtime = file.mtime() catch {
    error => return Err("cannot inspect input: \{error}")
  }
  let after_realpath = @fs.realpath(input_path) catch {
    _ => return Err("input changed while reading; retry with a stable file")
  }
  let after_path_size = @fs.file_size(input_path) catch {
    _ => return Err("input changed while reading; retry with a stable file")
  }
  let after_path_mtime = @fs.mtime(input_path) catch {
    _ => return Err("input changed while reading; retry with a stable file")
  }
  if after_size != size ||
    after_mtime != before_mtime ||
    after_path_size != size ||
    after_path_mtime != before_mtime ||
    normalize_path_case(after_realpath) != normalize_path_case(initial_realpath) {
    return Err("input changed while reading; retry with a stable file")
  }
  let raw = @moonframe_io.parse_csv_str(text) catch {
    error => return Err(error.to_string())
  }
  Ok(raw)
}

///|
pub async fn run_dataframe_adapter(
  input_path : String,
  output_path : String,
  run_id : String,
  start_time : String,
  complete_time : String,
) -> Result[AdapterResult, String] {
  run_dataframe_adapter_with_write_path(
    input_path, output_path, output_path, run_id, start_time, complete_time,
  )
}

///|
/// Run the adapter while writing Parquet to a distinct staging path. Lineage
/// still identifies the logical `output_path`, allowing the CLI transaction to
/// prepare both outputs before atomically replacing existing files.
pub async fn run_dataframe_adapter_staged(
  input_path : String,
  output_path : String,
  write_path : String,
  run_id : String,
  start_time : String,
  complete_time : String,
) -> Result[AdapterResult, String] {
  run_dataframe_adapter_with_write_path(
    input_path, output_path, write_path, run_id, start_time, complete_time,
  )
}

///|
async fn run_dataframe_adapter_with_write_path(
  input_path : String,
  output_path : String,
  write_path : String,
  run_id : String,
  start_time : String,
  complete_time : String,
) -> Result[AdapterResult, String] {
  match validate_run_metadata(run_id, start_time, complete_time) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  if paths_are_equivalent(input_path, output_path) ||
    paths_are_equivalent(input_path, write_path) {
    return Err("input and Parquet output paths must be distinct")
  }
  match validate_parquet_destination(write_path) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  if output_path != write_path {
    if paths_are_equivalent(output_path, write_path) {
      return Err("logical Parquet output and staging paths must be distinct")
    }
    match validate_parquet_destination(output_path) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  let raw = match read_stable_input(input_path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok(
    run_inner(
      raw, input_path, output_path, write_path, run_id, start_time, complete_time,
    ) catch {
      error => return Err(error.to_string())
    },
  )
}
