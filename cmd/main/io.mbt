///|
const MAX_INPUT_BYTES : Int64 = 67_108_864

///|
const MAX_SNAPSHOT_BYTES : Int64 = 67_174_400

///|
const MAX_EVENT_LINE_BYTES : Int32 = 1_048_576

///|
const MAX_INPUT_EVENTS : Int32 = 10_000

///|
/// Counts UTF-8 bytes without allocating an encoded copy of the input line.
/// String::length reports UTF-16 code units, which undercounts non-ASCII text.
fn utf8_byte_length(text : StringView) -> Int64 {
  let units = text.code_units()
  let mut bytes = 0L
  let mut index = 0
  while index < units.length() {
    let unit = units[index].to_int()
    if unit <= 127 {
      bytes += 1L
    } else if unit <= 2047 {
      bytes += 2L
    } else if unit >= 55296 &&
      unit <= 56319 &&
      index + 1 < units.length() &&
      units[index + 1].to_int() >= 56320 &&
      units[index + 1].to_int() <= 57343 {
      bytes += 4L
      index += 1
    } else {
      bytes += 3L
    }
    index += 1
  }
  bytes
}

///|
async fn read_bounded_text_limit(path : String, limit : Int64) -> String {
  let initial_kind = @fs.kind(path) catch {
    error => raise Failure::Failure("cannot read \{path}: \{error}")
  }
  if initial_kind != @fs.FileKind::Regular {
    raise Failure::Failure("\{path}: expected a regular file")
  }
  let initial_realpath = @fs.realpath(path) catch {
    error => raise Failure::Failure("cannot resolve \{path}: \{error}")
  }
  let file = @fs.open(path, mode=@fs.Mode::ReadOnly) catch {
    error => raise Failure::Failure("cannot read \{path}: \{error}")
  }
  defer file.close()
  let kind = file.kind()
  if kind != @fs.FileKind::Regular {
    raise Failure::Failure("\{path}: expected a regular file")
  }
  let opened_realpath = @fs.realpath(path) catch {
    _ =>
      raise Failure::Failure(
        "\{path}: input changed while opening; retry with a stable file",
      )
  }
  if normalize_path_case(opened_realpath) !=
    normalize_path_case(initial_realpath) {
    raise Failure::Failure(
      "\{path}: input changed while opening; retry with a stable file",
    )
  }
  file.lock(@fs.Lock::Shared) catch {
    error => raise Failure::Failure("cannot lock \{path}: \{error}")
  }
  let size = file.size() catch {
    error => raise Failure::Failure("cannot inspect \{path}: \{error}")
  }
  if size > limit {
    raise Failure::Failure(
      "\{path}: input exceeds the \{limit}-byte limit (actual: \{size} bytes)",
    )
  }
  let before_mtime = file.mtime() catch {
    error => raise Failure::Failure("cannot inspect \{path}: \{error}")
  }
  let path_size = @fs.file_size(path) catch {
    error => raise Failure::Failure("cannot inspect input path: \{error}")
  }
  let path_mtime = @fs.mtime(path) catch {
    error => raise Failure::Failure("cannot inspect input path: \{error}")
  }
  if path_size != size || path_mtime != before_mtime {
    raise Failure::Failure(
      "\{path}: input path identity changed before reading",
    )
  }
  let bytes = file.read_exactly(size.to_int()) catch {
    error =>
      raise Failure::Failure("cannot read \{path}: \{@debug.to_string(error)}")
  }
  let text = @utf8.decode(bytes) catch {
    _ => raise Failure::Failure("cannot read \{path}: MalformedText")
  }
  let after_size = file.size() catch {
    error => raise Failure::Failure("cannot inspect \{path}: \{error}")
  }
  let after_mtime = file.mtime() catch {
    error => raise Failure::Failure("cannot inspect \{path}: \{error}")
  }
  let after_realpath = @fs.realpath(path) catch {
    _ =>
      raise Failure::Failure(
        "\{path}: input changed while reading; retry with a stable file",
      )
  }
  let after_path_size = @fs.file_size(path) catch {
    _ =>
      raise Failure::Failure(
        "\{path}: input changed while reading; retry with a stable file",
      )
  }
  let after_path_mtime = @fs.mtime(path) catch {
    _ =>
      raise Failure::Failure(
        "\{path}: input changed while reading; retry with a stable file",
      )
  }
  if after_size != size ||
    after_mtime != before_mtime ||
    after_path_size != size ||
    after_path_mtime != before_mtime ||
    normalize_path_case(after_realpath) != normalize_path_case(initial_realpath) {
    raise Failure::Failure(
      "\{path}: input changed while reading; retry with a stable file",
    )
  }
  let text_bytes = utf8_byte_length(text)
  if text_bytes > limit {
    raise Failure::Failure(
      "\{path}: input exceeds the \{limit}-byte limit (actual: \{text_bytes} bytes)",
    )
  }
  text
}

///|
async fn read_bounded_text(path : String) -> String {
  read_bounded_text_limit(path, MAX_INPUT_BYTES)
}

///|
const ATOMIC_TEMP_ALPHABET : String = "0123456789abcdefghijklmnopqrstuvwxyz"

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
    let mut suffix = @env.now().to_string()
    match @env.rand(8) {
      Some(bytes) =>
        for byte in bytes {
          suffix = suffix + byte.to_hex()
        }
      None => ()
    }
    basename = ".moonlineage-tmp-\{suffix}"
  }
  @path.Path(parent).join(@path.Path(basename)).to_string()
}

///|
async fn remove_replacement_backup(path : String) -> Result[Unit, String] {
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
async fn choose_replacement_backup(
  path : String,
  staging : String,
) -> Result[String, String] {
  let mut attempt = 0
  while attempt < 128 {
    let candidate = atomic_temp_path(path, attempt)
    let key = normalize_path_case(candidate)
    if key != normalize_path_case(path) && key != normalize_path_case(staging) {
      let exists = @fs.exists(candidate) catch { _ => true }
      if !exists {
        return Ok(candidate)
      }
    }
    attempt += 1
  }
  Err("no replacement backup path was available")
}

///|
async fn publish_text_with_windows_readonly_fallback(
  temporary : String,
  path : String,
  initial_error : String,
) -> Unit {
  if @path.sep != '\\' {
    raise Failure::Failure(
      "cannot replace text output \{path}: \{initial_error}",
    )
  }
  let existing_kind = @fs.kind(path) catch {
    error =>
      raise Failure::Failure(
        "cannot inspect replace-blocked output \{path}: \{error}",
      )
  }
  if existing_kind != @fs.FileKind::Regular {
    raise Failure::Failure(
      "cannot replace text output \{path}: \{initial_error}",
    )
  }
  let backup = match choose_replacement_backup(path, temporary) {
    Ok(value) => value
    Err(message) =>
      raise Failure::Failure(
        "cannot replace text output \{path}: \{initial_error}; \{message}",
      )
  }
  @fs.rename(path, backup, replace=false) catch {
    error =>
      raise Failure::Failure(
        "cannot replace text output \{path}: \{initial_error}; cannot move existing output: \{error}",
      )
  }
  let published : Result[Unit, String] = Ok(
    @fs.rename(temporary, path, replace=false),
  ) catch {
    error => Err(error.to_string())
  }
  match published {
    Ok(_) => ()
    Err(error) => {
      @fs.rename(backup, path, replace=false) catch {
        restore_error =>
          raise Failure::Failure(
            "cannot publish text output \{path}: \{error}; cannot restore backup \{backup}: \{restore_error}",
          )
      }
      raise Failure::Failure(
        "cannot publish text output \{path} from replacement staging: \{error}",
      )
    }
  }
  match remove_replacement_backup(backup) {
    Ok(_) => ()
    Err(cleanup_error) => {
      let rolled_back : Result[Unit, String] = Ok(
        @fs.rename(path, temporary, replace=false),
      ) catch {
        error => Err(error.to_string())
      }
      match rolled_back {
        Ok(_) => {
          @fs.rename(backup, path, replace=false) catch {
            restore_error => {
              @fs.rename(temporary, path, replace=false) catch {
                _ => ()
              }
              raise Failure::Failure(
                "text output was published but backup cleanup failed (\{cleanup_error}); restore failed (\{restore_error}); backup remains at \{backup}",
              )
            }
          }
          @fs.remove(temporary, allow_missing=true) catch {
            _ => ()
          }
          raise Failure::Failure(
            "text output replacement rolled back because backup cleanup failed: \{cleanup_error}",
          )
        }
        Err(error) =>
          raise Failure::Failure(
            "text output was published but backup cleanup failed (\{cleanup_error}) and rollback staging failed (\{error}); backup remains at \{backup}",
          )
      }
    }
  }
}

///|
async fn write_text_atomic(path : String, text : String) -> Unit {
  if is_coordination_lock_basename(@path.Path(path).basename().to_owned()) {
    raise Failure::Failure(
      "output path uses a reserved MoonLineage temporary filename",
    )
  }
  let output_name = @path.Path(path).basename().to_owned()
  let mut attempt = 0
  let mut temporary = ""
  let mut last_error = "no atomic staging path was available"
  let mut reserved_file : @fs.File? = None
  while attempt < 128 {
    let candidate = atomic_temp_path(path, attempt)
    let candidate_name = @path.Path(candidate).basename().to_owned()
    if normalize_path_case(candidate_name) != normalize_path_case(output_name) {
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
      "cannot reserve temporary output for \{path}: \{last_error}",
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
    error =>
      raise Failure::Failure(
        "cannot write temporary output for \{path}: \{@debug.to_string(error)}",
      )
  }
  file.sync(only_data=false) catch {
    error =>
      raise Failure::Failure(
        "cannot sync temporary output for \{path}: \{@debug.to_string(error)}",
      )
  }
  file.close()
  file_closed = true
  let published : Result[Unit, String] = Ok(
    @fs.rename(temporary, path, replace=true),
  ) catch {
    error => Err(error.to_string())
  }
  match published {
    Ok(_) => ()
    Err(initial_error) =>
      publish_text_with_windows_readonly_fallback(
        temporary, path, initial_error,
      )
  }
}

///|
fn cli_needs_escape(code : Int32) -> Bool {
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
/// Escape control, line-separator, and bidi formatting characters so untrusted
/// lineage names cannot inject terminal escapes or forge report lines.
fn cli_label(value : String) -> String {
  let mut needs_escape = false
  for char in value {
    let code = char.to_int()
    if cli_needs_escape(code) {
      needs_escape = true
      break
    }
  }
  if !needs_escape {
    return value
  }
  let output = StringBuilder()
  for char in value {
    let code = char.to_int()
    if cli_needs_escape(code) {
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
/// Escape unsafe characters inside already-serialized JSON with JSON unicode
/// escapes. Consumers decode the exact same string while terminals cannot
/// interpret control or bidirectional formatting characters.
fn json_cli_safe(value : String) -> String {
  let output = StringBuilder()
  let mut in_string = false
  let mut escaped = false
  for char in value {
    let code = char.to_int()
    if !in_string {
      if char == '"' {
        in_string = true
      }
      output.write_char(char)
    } else if escaped {
      escaped = false
      output.write_char(char)
    } else if char == '\\' {
      escaped = true
      output.write_char(char)
    } else if char == '"' {
      in_string = false
      output.write_char(char)
    } else if cli_needs_escape(code) {
      output.write("\\u")
      let mut shift = 12
      while shift >= 0 {
        let nibble = (code >> shift) & 15
        let unit = if nibble < 10 { 48 + nibble } else { 87 + nibble }
        output.write_char(unit.unsafe_to_char())
        shift -= 4
      }
    } else {
      output.write_char(char)
    }
  }
  output.to_string()
}
