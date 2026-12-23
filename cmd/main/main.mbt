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
  @fs.rename(temporary, path, replace=true)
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

///|
fn print_dataset_list(
  title : String,
  values : Array[@moonlineage.DatasetId],
) -> Unit {
  println("\{title}: \{values.length()}")
  for value in values {
    println("  - \{cli_label(value.qualified_name())}")
  }
}

///|
fn print_job_list(title : String, values : Array[@moonlineage.JobId]) -> Unit {
  println("\{title}: \{values.length()}")
  for value in values {
    println("  - \{cli_label(value.qualified_name())}")
  }
}

///|
fn dataset_id_json(value : @moonlineage.DatasetId) -> Json {
  Json::object({
    "namespace": Json::string(value.namespace_id()),
    "name": Json::string(value.name()),
  })
}

///|
fn job_id_json(value : @moonlineage.JobId) -> Json {
  Json::object({
    "namespace": Json::string(value.namespace_id()),
    "name": Json::string(value.name()),
  })
}

///|
fn optional_string_json(value : String?) -> Json {
  match value {
    Some(text) => Json::string(text)
    None => Json::null()
  }
}

///|
fn print_query_json(
  direction : String,
  target : @moonlineage.DatasetId,
  datasets : Array[@moonlineage.DatasetId],
  jobs : Array[@moonlineage.JobId],
) -> Unit {
  let dataset_values = []
  for value in datasets {
    dataset_values.push(dataset_id_json(value))
  }
  let job_values = []
  for value in jobs {
    job_values.push(job_id_json(value))
  }
  let report = Json::object({
    "schema": Json::string("moonlineage.impact-report.v1"),
    "direction": Json::string(direction),
    "target": dataset_id_json(target),
    "datasets": Json::array(dataset_values),
    "jobs": Json::array(job_values),
  })
  println(json_cli_safe(report.stringify(indent=2)))
}

///|
fn require_known_dataset(
  graph : @moonlineage.LineageGraph,
  target : @moonlineage.DatasetId,
) -> Unit {
  if !graph.contains_dataset(target) {
    eprintln(
      "lineage query failed: dataset not found: \{cli_label(target.qualified_name())}",
    )
    @env.exit(2)
  }
}

///|
fn validate_python_consumer_events(
  events : Array[@moonlineage.OpenLineageEvent],
) -> Result[Unit, String] {
  let mut index = 0
  while index < events.length() {
    match
      @moonlineage.validate_openlineage_python_time(events[index].event_time()) {
      Ok(_) => ()
      Err(message) => return Err("event \{index + 1}: \{message}")
    }
    index += 1
  }
  Ok(())
}

///|
fn print_validation_json(
  input_events : Int32,
  graph : @moonlineage.LineageGraph,
) -> Unit {
  let report = Json::object({
    "schema": Json::string("moonlineage.validation-report.v1"),
    "valid": Json::boolean(true),
    "input_events": Json::number(input_events.to_double()),
    "run_events": Json::number(graph.event_count().to_double()),
    "jobs": Json::number(graph.job_count().to_double()),
    "datasets": Json::number(graph.dataset_count().to_double()),
  })
  println(json_cli_safe(report.stringify(indent=2)))
}

///|
fn demo() -> Unit {
  let graph = @moonlineage.LineageGraph::new()
  let raw = @moonlineage.DatasetId::new("s3", "raw/orders")
  let curated = @moonlineage.DatasetId::new("s3", "curated/orders")
  let features = @moonlineage.DatasetId::new("warehouse", "ml/orders_features")
  let model = @moonlineage.DatasetId::new("ml", "fraud-model-v3")
  let clean = @moonlineage.LineageEvent::new(
    "2026-12-03T08:00:00Z",
    "https://github.com/404-32/byc003",
    @moonlineage.Complete,
    "11111111-1111-4111-8111-111111111111",
    @moonlineage.JobId::new("orders", "clean"),
    [@moonlineage.DatasetRef::new(raw)],
    [@moonlineage.DatasetRef::new(curated)],
  )
  let build_features = @moonlineage.LineageEvent::new(
    "2026-12-03T08:10:00Z",
    "https://github.com/404-32/byc003",
    @moonlineage.Complete,
    "22222222-2222-4222-8222-222222222222",
    @moonlineage.JobId::new("ml", "build_features"),
    [@moonlineage.DatasetRef::new(curated)],
    [@moonlineage.DatasetRef::new(features)],
  )
  let train = @moonlineage.LineageEvent::new(
    "2026-12-03T08:20:00Z",
    "https://github.com/404-32/byc003",
    @moonlineage.Complete,
    "33333333-3333-4333-8333-333333333333",
    @moonlineage.JobId::new("ml", "train"),
    [@moonlineage.DatasetRef::new(features)],
    [@moonlineage.DatasetRef::new(model)],
  )
  ignore(graph.ingest([clean, build_features, train]))
  println("MoonLineage demo")
  println(
    "Graph: \{graph.event_count()} events, \{graph.job_count()} jobs, \{graph.dataset_count()} datasets",
  )
  print_dataset_list("Downstream impact", graph.downstream_datasets(raw))
  print_job_list("Affected jobs", graph.impacted_jobs(raw))
}

///|
fn usage() -> Unit {
  println("MoonLineage")
  println("  moon run cmd/main")
  println(
    "  moon run cmd/main -- validate [--consumer-compatible] <events.ndjson>",
  )
  println(
    "  moon run cmd/main -- validate-json [--consumer-compatible] <events.ndjson>",
  )
  println("  moon run cmd/main -- roundtrip <input.ndjson> <output.ndjson>")
  println("  moon run cmd/main -- impact <events.ndjson> <namespace> <dataset>")
  println(
    "  moon run cmd/main -- impact-json <events.ndjson> <namespace> <dataset>",
  )
  println(
    "  moon run cmd/main -- upstream <events.ndjson> <namespace> <dataset>",
  )
  println(
    "  moon run cmd/main -- upstream-json <events.ndjson> <namespace> <dataset>",
  )
  println("  moon run cmd/main -- status <events.ndjson> <namespace> <job>")
  println(
    "  moon run cmd/main -- status-json <events.ndjson> <namespace> <job>",
  )
  println("  moon run cmd/main -- snapshot <events.ndjson> <snapshot.json>")
  println(
    "  moon run cmd/main -- snapshot-update <snapshot.json> <events.ndjson> <snapshot.json>",
  )
  println("  moon run cmd/main -- replay <snapshot.json>")
  println(
    "  moon run cmd/main -- --snapshot <snapshot.json> <impact|impact-json|upstream|upstream-json|status|status-json> ...",
  )
  println(
    "  moon run cmd/main -- report <events.ndjson> <report.html> <namespace> <dataset>",
  )
  println("  moon run cmd/main -- schema-check <before.json> <after.json>")
  println("  moon run cmd/main -- column-lineage <query.sql>")
  println("")
  println(
    "Input is one OpenLineage RunEvent, DatasetEvent, or JobEvent JSON object per line.",
  )
}

///|
async fn load_events(path : String) -> Array[@moonlineage.OpenLineageEvent] {
  let text = read_bounded_text(path)
  let text_bytes = utf8_byte_length(text)
  if text_bytes <= MAX_EVENT_LINE_BYTES.to_int64() {
    match @moonlineage.decode_openlineage_event_text(text) {
      Ok(event) => return [event]
      Err(_) => ()
    }
  }
  let events = []
  let mut line_number = 0
  let mut event_count = 0
  let mut line_start = 0
  let mut search_start = 0
  while true {
    let line_end = match
      text.clamped_view(start=search_start).find_code_unit(10) {
      Some(relative) => search_start + relative
      None => text.length()
    }
    let part = text.clamped_view(start=line_start, end=line_end)
    line_number += 1
    let line = part.trim()
    let measured_line = match part.strip_suffix("\r") {
      Some(value) => value
      None => part
    }
    if utf8_byte_length(measured_line) > MAX_EVENT_LINE_BYTES.to_int64() {
      raise Failure::Failure(
        "line \{line_number}: exceeds the 1048576-byte line limit",
      )
    }
    if !line.is_empty() {
      event_count += 1
      if event_count > MAX_INPUT_EVENTS {
        raise Failure::Failure(
          "input exceeds the 10000-event limit at line \{line_number}",
        )
      }
      match @moonlineage.decode_openlineage_event_text(line) {
        Ok(event) => events.push(event)
        Err(message) =>
          raise Failure::Failure("line \{line_number}: \{message}")
      }
    }
    if line_end == text.length() {
      break
    }
    search_start = line_end + 1
    line_start = search_start
  }
  if events.is_empty() {
    raise Failure::Failure("input contains no OpenLineage events")
  }
  events
}

///|
async fn load_graph(path : String) -> @moonlineage.LineageGraph {
  let graph = @moonlineage.LineageGraph::new()
  for event in load_events(path) {
    graph.apply_openlineage_event(event)
  }
  graph
}

///|
async fn load_query_graph(
  path : String,
  from_snapshot : Bool,
) -> @moonlineage.LineageGraph {
  if from_snapshot {
    load_snapshot(path)
  } else {
    load_graph(path)
  }
}

///|
async fn roundtrip_file(input_path : String, output_path : String) -> Unit {
  let events = load_events(input_path)
  let output = StringBuilder()
  for event in events {
    output.write(@moonlineage.encode_openlineage_event_text(event))
    output.write_char('\n')
  }
  write_text_atomic(output_path, output.to_string())
  println("roundtrip: \{events.length()} OpenLineage events")
}

///|
async fn load_snapshot(path : String) -> @moonlineage.LineageGraph {
  let text = read_bounded_text_limit(path, MAX_SNAPSHOT_BYTES)
  match @moonlineage.validate_snapshot_json_nesting(text) {
    Ok(_) => ()
    Err(message) => raise Failure::Failure("invalid snapshot JSON: \{message}")
  }
  let value = @json.parse(
    text,
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  ) catch {
    error =>
      raise Failure::Failure("invalid snapshot JSON: \{error.to_string()}")
  }
  match value {
    Object(object) =>
      match object.get("events") {
        Some(Array(events)) =>
          if events.length() > MAX_INPUT_EVENTS {
            raise Failure::Failure(
              "$.events: snapshot exceeds the 10000-event limit",
            )
          }
        _ => ()
      }
    _ => ()
  }
  match @moonlineage.replay_snapshot_json(value) {
    Ok(graph) => graph
    Err(message) => raise Failure::Failure(message)
  }
}

///|
struct SchemaInput {
  fields : Array[@moonlineage.SchemaField]
  dataset : @moonlineage.DatasetId?
}

///|
async fn load_schema(path : String) -> SchemaInput {
  let text = read_bounded_text(path)
  match @moonlineage.validate_json_nesting(text) {
    Ok(_) => ()
    Err(message) => raise Failure::Failure("invalid schema JSON: \{message}")
  }
  let value = @json.parse(
    text,
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  ) catch {
    error => raise Failure::Failure("invalid schema JSON: \{error.to_string()}")
  }
  let fields = match @moonlineage.decode_schema_json(value) {
    Ok(fields) => fields
    Err(message) => raise Failure::Failure(message)
  }
  let dataset = match value {
    Object(object) =>
      if object.contains("namespace") && object.contains("name") {
        let decoded = match @moonlineage.decode_dataset(value, "$") {
          Ok(value) => value
          Err(message) => raise Failure::Failure(message)
        }
        Some(decoded.id)
      } else {
        None
      }
    _ => None
  }
  { fields, dataset, }
}

///|
async fn write_snapshot_atomic(
  output_path : String,
  graph : @moonlineage.LineageGraph,
) -> Unit {
  let text = graph.snapshot_json_text()
  let bytes = utf8_byte_length(text)
  if bytes > MAX_SNAPSHOT_BYTES {
    raise Failure::Failure(
      "snapshot exceeds the 67174400-byte limit (actual: \{bytes} bytes)",
    )
  }
  write_text_atomic(output_path, text)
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
fn snapshot_lock_casefold(value : String) -> String {
  let lowered = StringBuilder()
  for char in value {
    lowered.write_char(char.to_ascii_lowercase())
  }
  lowered.to_string()
}

///|
fn is_coordination_lock_basename(name : String) -> Bool {
  let lowered = snapshot_lock_casefold(name)
  let prefixes = ["moonlineage-adapter-output-", "moonlineage-snapshot-output-"]
  for prefix in prefixes {
    if lowered.has_prefix(prefix) && lowered.has_suffix(".lock") {
      let middle_length = lowered.length() - prefix.length() - 5
      if middle_length >= 1 && middle_length <= 4 {
        let mut valid = true
        let mut index = prefix.length()
        let end = prefix.length() + middle_length
        while index < end {
          let unit = lowered.code_unit_at(index).to_int()
          if !((unit >= 48 && unit <= 57) || (unit >= 97 && unit <= 102)) {
            valid = false
            break
          }
          index += 1
        }
        if valid {
          return true
        }
      }
    }
  }
  if lowered.has_prefix("moonlineage-adapter-") &&
    lowered.has_suffix(".txn.json") {
    let middle_length = lowered.length() - 20 - 9
    if middle_length >= 1 && middle_length <= 128 {
      let mut valid = true
      let mut index = 20
      let end = 20 + middle_length
      while index < end {
        let unit = lowered.code_unit_at(index).to_int()
        if !((unit >= 48 && unit <= 57) ||
          (unit >= 97 && unit <= 122) ||
          unit == 45 ||
          unit == 95) {
          valid = false
          break
        }
        index += 1
      }
      if valid {
        return true
      }
    }
  }
  if lowered.has_prefix(".moonlineage-txn-") && lowered.has_suffix(".tmp") {
    return true
  }
  false
}

///|
fn snapshot_lock_nonempty_env(name : String) -> String? {
  match @env.get_env_var(name) {
    Some(value) => if value.is_empty() { None } else { Some(value) }
    None => None
  }
}

///|
fn snapshot_lock_temp_dir() -> String? {
  if @path.sep == '\\' {
    match snapshot_lock_nonempty_env("TEMP") {
      Some(value) => Some(value)
      None =>
        match snapshot_lock_nonempty_env("TMP") {
          Some(value) => Some(value)
          None => None
        }
    }
  } else {
    match snapshot_lock_nonempty_env("TMPDIR") {
      Some(value) => Some(value)
      None => Some("/tmp")
    }
  }
}

///|
async fn snapshot_lock_identity(path : String) -> String {
  let raw = @path.Path(path)
  let parent = raw.dirname().to_string()
  let parent_real = @fs.realpath(parent) catch {
    _ => {
      let resolved_parent = @path.Path(parent).resolve() catch {
        _ => @path.Path(parent).normalize()
      }
      resolved_parent.to_string()
    }
  }
  // Lock at directory granularity so OS case and normalization aliases of
  // the same output cannot select different lock files.
  snapshot_lock_casefold(parent_real)
}

///|
fn snapshot_lock_shard(identity : String) -> String {
  let mut hash = 14695981039346656037UL
  for unit in identity.code_units() {
    hash = (hash ^ unit.to_uint64()) * 1099511628211UL
  }
  (hash % 4096UL).to_string(radix=16)
}

///|
async fn acquire_snapshot_update_lock(
  output_path : String,
) -> Result[@fs.File, String] {
  if is_coordination_lock_basename(
      @path.Path(output_path).basename().to_owned(),
    ) {
    return Err("snapshot output path collides with the coordination lock")
  }
  let identity = snapshot_lock_identity(output_path)
  let shard = snapshot_lock_shard(identity)
  let directory = match snapshot_lock_temp_dir() {
    None => return Err("cannot determine the system temporary directory")
    Some(value) => value
  }
  let lock_path = @path.Path(directory)
    .join(@path.Path("moonlineage-snapshot-output-\{shard}.lock"))
    .to_string()
  if aliases_existing_file(lock_path, output_path) {
    return Err("snapshot output path collides with the coordination lock")
  }
  let file = @fs.open(
    lock_path,
    mode=@fs.Mode::ReadOnly,
    create_mode=@fs.CreateMode::OpenOrCreate,
  ) catch {
    error => return Err("cannot open snapshot update lock: \{error}")
  }
  file.lock(@fs.Lock::Exclusive) catch {
    _ => {
      file.close()
      return Err("cannot lock snapshot update output")
    }
  }
  Ok(file)
}

///|
async fn aliases_existing_file(
  input_path : String,
  output_path : String,
) -> Bool {
  if input_path == output_path {
    return true
  }
  let input_real = @fs.realpath(input_path) catch { _ => return false }
  let output_real = @fs.realpath(output_path) catch { _ => return false }
  normalize_path_case(input_real) == normalize_path_case(output_real)
}

///|
async fn snapshot_file(input_path : String, output_path : String) -> Unit {
  if aliases_existing_file(input_path, output_path) {
    raise Failure::Failure(
      "input events and snapshot output paths must be distinct",
    )
  }
  let output_lock = match acquire_snapshot_update_lock(output_path) {
    Ok(value) => value
    Err(message) => raise Failure::Failure(message)
  }
  defer {
    output_lock.unlock()
    output_lock.close()
  }
  let graph = load_graph(input_path)
  write_snapshot_atomic(output_path, graph)
  println("snapshot: \{graph.loaded_event_count()} OpenLineage events")
}

///|
async fn update_snapshot_file(
  snapshot_path : String,
  events_path : String,
  output_path : String,
) -> Unit {
  if aliases_existing_file(snapshot_path, events_path) {
    raise Failure::Failure("snapshot and events input paths must be distinct")
  }
  if aliases_existing_file(events_path, output_path) {
    raise Failure::Failure(
      "events input and snapshot output paths must be distinct",
    )
  }
  let output_lock = match acquire_snapshot_update_lock(output_path) {
    Ok(value) => value
    Err(message) => raise Failure::Failure(message)
  }
  defer {
    output_lock.unlock()
    output_lock.close()
  }
  let graph = load_snapshot(snapshot_path)
  let events = load_events(events_path)
  for event in events {
    graph.apply_openlineage_event(event)
  }
  if graph.loaded_event_count() > MAX_INPUT_EVENTS {
    raise Failure::Failure("combined snapshot exceeds the 10000-event limit")
  }
  write_snapshot_atomic(output_path, graph)
  println(
    "snapshot updated: \{graph.loaded_event_count()} unique OpenLineage events from \{events.length()} new inputs",
  )
}

///|
async fn main {
  let raw_args = @env.args()
  let snapshot_query = raw_args.length() > 3 &&
    raw_args[1] == "--snapshot" &&
    (
      raw_args[3] == "impact" ||
      raw_args[3] == "impact-json" ||
      raw_args[3] == "upstream" ||
      raw_args[3] == "upstream-json" ||
      raw_args[3] == "status" ||
      raw_args[3] == "status-json"
    )
  let args = if snapshot_query {
    let shifted = [raw_args[0]]
    let mut index = 3
    while index < raw_args.length() {
      shifted.push(raw_args[index])
      index += 1
    }
    shifted.insert(2, raw_args[2])
    shifted
  } else {
    raw_args
  }
  if args.length() <= 1 {
    demo()
    return
  }
  match args[1] {
    "demo" => demo()
    "help" | "--help" | "-h" => usage()
    "validate" =>
      if args.length() == 3 ||
        (args.length() == 4 && args[2] == "--consumer-compatible") {
        let python_compatible = args.length() == 4
        let path = if python_compatible { args[3] } else { args[2] }
        let events = load_events(path) catch {
          error => {
            eprintln("validation failed: \{cli_label(error.to_string())}")
            @env.exit(2)
          }
        }
        if python_compatible {
          match validate_python_consumer_events(events) {
            Ok(_) => ()
            Err(message) => {
              eprintln("validation failed: \{cli_label(message)}")
              @env.exit(2)
            }
          }
        }
        let graph = @moonlineage.LineageGraph::new()
        for event in events {
          graph.apply_openlineage_event(event)
        }
        println(
          "valid: \{events.length()} events, \{graph.event_count()} run events, \{graph.job_count()} jobs, \{graph.dataset_count()} datasets",
        )
      } else {
        usage()
        @env.exit(2)
      }
    "validate-json" =>
      if args.length() == 3 ||
        (args.length() == 4 && args[2] == "--consumer-compatible") {
        let python_compatible = args.length() == 4
        let path = if python_compatible { args[3] } else { args[2] }
        let events = load_events(path) catch {
          error => {
            eprintln("validation failed: \{cli_label(error.to_string())}")
            @env.exit(2)
          }
        }
        if python_compatible {
          match validate_python_consumer_events(events) {
            Ok(_) => ()
            Err(message) => {
              eprintln("validation failed: \{cli_label(message)}")
              @env.exit(2)
            }
          }
        }
        let graph = @moonlineage.LineageGraph::new()
        for event in events {
          graph.apply_openlineage_event(event)
        }
        print_validation_json(events.length(), graph)
      } else {
        usage()
        @env.exit(2)
      }
    "roundtrip" =>
      if args.length() == 4 {
        roundtrip_file(args[2], args[3]) catch {
          error => {
            eprintln("roundtrip failed: \{cli_label(error.to_string())}")
            @env.exit(2)
          }
        }
      } else {
        usage()
        @env.exit(2)
      }
    "impact" =>
      if args.length() == 5 {
        let graph = load_query_graph(args[2], snapshot_query) catch {
          error => {
            eprintln("lineage load failed: \{cli_label(error.to_string())}")
            @env.exit(2)
          }
        }
        let target = @moonlineage.DatasetId::new(args[3], args[4])
        require_known_dataset(graph, target)
        print_dataset_list(
          "Downstream impact",
          graph.downstream_datasets(target),
        )
        print_job_list("Affected jobs", graph.impacted_jobs(target))
      } else {
        usage()
        @env.exit(2)
      }
    "impact-json" =>
      if args.length() == 5 {
        let graph = load_query_graph(args[2], snapshot_query) catch {
          error => {
            eprintln("lineage load failed: \{cli_label(error.to_string())}")
            @env.exit(2)
          }
        }
        let target = @moonlineage.DatasetId::new(args[3], args[4])
        require_known_dataset(graph, target)
        print_query_json(
          "downstream",
          target,
          graph.downstream_datasets(target),
          graph.impacted_jobs(target),
        )
      } else {
        usage()
        @env.exit(2)
      }
    "upstream" =>
      if args.length() == 5 {
        let graph = load_query_graph(args[2], snapshot_query) catch {
          error => {
            eprintln("lineage load failed: \{cli_label(error.to_string())}")
            @env.exit(2)
          }
        }
        let target = @moonlineage.DatasetId::new(args[3], args[4])
        require_known_dataset(graph, target)
        print_dataset_list("Upstream datasets", graph.upstream_datasets(target))
        print_job_list("Upstream jobs", graph.upstream_jobs(target))
      } else {
        usage()
        @env.exit(2)
      }
    "upstream-json" =>
      if args.length() == 5 {
        let graph = load_query_graph(args[2], snapshot_query) catch {
          error => {
            eprintln("lineage load failed: \{cli_label(error.to_string())}")
            @env.exit(2)
          }
        }
        let target = @moonlineage.DatasetId::new(args[3], args[4])
        require_known_dataset(graph, target)
        print_query_json(
          "upstream",
          target,
          graph.upstream_datasets(target),
          graph.upstream_jobs(target),
        )
      } else {
        usage()
        @env.exit(2)
      }
    "status" =>
      if args.length() == 5 {
        let graph = load_query_graph(args[2], snapshot_query) catch {
          error => {
            eprintln("lineage load failed: \{cli_label(error.to_string())}")
            @env.exit(2)
          }
        }
        let job = @moonlineage.JobId::new(args[3], args[4])
        match graph.job_status(job) {
          None => {
            eprintln("job not found: \{cli_label(job.qualified_name())}")
            @env.exit(2)
          }
          Some(status) => {
            println("Job: \{cli_label(status.job.qualified_name())}")
            println("Lifecycle: \{status.lifecycle_state.label()}")
            println("Active runs: \{status.active_runs}")
            match (status.current_run_id, status.latest_event_type) {
              (Some(run_id), Some(event_type)) => {
                println("Current run: \{run_id}")
                println("Latest event: \{event_type.event_type()}")
                println(
                  "Latest event time: \{status.latest_event_time.unwrap()}",
                )
              }
              _ => println("Current run: none")
            }
          }
        }
      } else {
        usage()
        @env.exit(2)
      }
    "status-json" =>
      if args.length() == 5 {
        let graph = load_query_graph(args[2], snapshot_query) catch {
          error => {
            eprintln("lineage load failed: \{cli_label(error.to_string())}")
            @env.exit(2)
          }
        }
        let job = @moonlineage.JobId::new(args[3], args[4])
        match graph.job_status(job) {
          None => {
            eprintln("job not found: \{cli_label(job.qualified_name())}")
            @env.exit(2)
          }
          Some(status) => {
            let report = Json::object({
              "schema": Json::string("moonlineage.job-status.v1"),
              "job": job_id_json(status.job),
              "lifecycle": Json::string(status.lifecycle_state.label()),
              "active_runs": Json::number(status.active_runs.to_double()),
              "current_run_id": optional_string_json(status.current_run_id),
              "latest_event_type": optional_string_json(
                match status.latest_event_type {
                  Some(value) => Some(value.event_type())
                  None => None
                },
              ),
              "latest_event_time": optional_string_json(
                status.latest_event_time,
              ),
            })
            println(json_cli_safe(report.stringify(indent=2)))
          }
        }
      } else {
        usage()
        @env.exit(2)
      }
    "snapshot" =>
      if args.length() == 4 {
        snapshot_file(args[2], args[3]) catch {
          error => {
            eprintln("snapshot failed: \{cli_label(error.to_string())}")
            @env.exit(2)
          }
        }
      } else {
        usage()
        @env.exit(2)
      }
    "snapshot-update" =>
      if args.length() == 5 {
        update_snapshot_file(args[2], args[3], args[4]) catch {
          error => {
            eprintln("snapshot update failed: \{cli_label(error.to_string())}")
            @env.exit(2)
          }
        }
      } else {
        usage()
        @env.exit(2)
      }
    "replay" =>
      if args.length() == 3 {
        let graph = load_snapshot(args[2]) catch {
          error => {
            eprintln("snapshot replay failed: \{cli_label(error.to_string())}")
            @env.exit(2)
          }
        }
        println(
          "replayed: \{graph.loaded_event_count()} events, \{graph.job_count()} jobs, \{graph.dataset_count()} datasets",
        )
      } else {
        usage()
        @env.exit(2)
      }
    "report" =>
      if args.length() == 6 {
        report_file(args[2], args[3], args[4], args[5]) catch {
          error => {
            eprintln("report failed: \{cli_label(error.to_string())}")
            @env.exit(2)
          }
        }
      } else {
        usage()
        @env.exit(2)
      }
    "schema-check" =>
      if args.length() == 4 {
        let before = load_schema(args[2]) catch {
          error => {
            eprintln("before schema failed: \{cli_label(error.to_string())}")
            @env.exit(2)
          }
        }
        let after = load_schema(args[3]) catch {
          error => {
            eprintln("after schema failed: \{cli_label(error.to_string())}")
            @env.exit(2)
          }
        }
        match (before.dataset, after.dataset) {
          (Some(before_dataset), Some(after_dataset)) =>
            if before_dataset != after_dataset {
              eprintln(
                "schema datasets differ: \{cli_label(before_dataset.qualified_name())} != \{cli_label(after_dataset.qualified_name())}",
              )
              @env.exit(2)
            }
          _ => ()
        }
        let report = @moonlineage.schema_compatibility_report(
          before.fields,
          after.fields,
        )
        println(json_cli_safe(report.to_json().stringify(indent=2)))
        if !report.compatible() {
          @env.exit(3)
        }
      } else {
        usage()
        @env.exit(2)
      }
    "column-lineage" =>
      if args.length() == 3 {
        let sql = read_bounded_text_limit(
          args[2],
          @moonlineage.MAX_COLUMN_LINEAGE_SQL_BYTES.to_int64(),
        ) catch {
          error => {
            eprintln("column lineage failed: \{cli_label(error.to_string())}")
            @env.exit(2)
          }
        }
        let report = match @moonlineage.parse_column_lineage_sql(sql) {
          Ok(value) => value
          Err(message) => {
            eprintln("column lineage failed: \{cli_label(message)}")
            @env.exit(2)
          }
        }
        println(json_cli_safe(report.to_json().stringify(indent=2)))
      } else {
        usage()
        @env.exit(2)
      }
    _ => {
      usage()
      @env.exit(2)
    }
  }
}
