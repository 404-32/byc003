///|
pub const SNAPSHOT_SCHEMA = "moonlineage.snapshot.v1"

///|
pub fn LineageGraph::snapshot_json(self : LineageGraph) -> Json {
  let events = []
  for event in self.source_events {
    events.push(encode_openlineage_event(event))
  }
  Json::object({
    "schema": Json::string(SNAPSHOT_SCHEMA),
    "openlineageSpecVersion": Json::string(OPENLINEAGE_SPEC_VERSION),
    "events": Json::array(events),
  })
}

///|
pub fn LineageGraph::snapshot_json_text(self : LineageGraph) -> String {
  json_stringify_iterative(self.snapshot_json())
}

///|
pub fn replay_snapshot_json(value : Json) -> Result[LineageGraph, String] {
  match
    validate_json_value_nesting_limit(value, MAX_SNAPSHOT_JSON_NESTING_DEPTH) {
    Ok(_) => ()
    Err(message) => return Err("$: \{message}")
  }
  let object = match expect_object(value, "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let schema = match required_string(object, "schema", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if schema != SNAPSHOT_SCHEMA {
    return Err("$.schema: unsupported MoonLineage snapshot version")
  }
  let spec_version = match
    required_string(object, "openlineageSpecVersion", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if spec_version != OPENLINEAGE_SPEC_VERSION {
    return Err("$.openlineageSpecVersion: unsupported OpenLineage version")
  }
  let events_json = match required(object, "events", "$") {
    Ok(Array(values)) => values
    Ok(_) => return Err("$.events: expected array")
    Err(message) => return Err(message)
  }
  let graph = LineageGraph::new()
  let mut index = 0
  while index < events_json.length() {
    let event = match decode_openlineage_event(events_json[index]) {
      Ok(value) => value
      Err(message) => return Err("$.events[\{index}]: \{message}")
    }
    match graph.apply_openlineage_event_checked(event) {
      Ok(_) => ()
      Err(message) =>
        return Err("$.events[\{index}]: event rejected: \{message}")
    }
    index += 1
  }
  Ok(graph)
}

///|
pub fn replay_snapshot_json_text(
  input : StringView,
) -> Result[LineageGraph, String] {
  match validate_snapshot_json_nesting(input) {
    Ok(_) => ()
    Err(message) => return Err("invalid snapshot JSON: \{message}")
  }
  let value = @json.parse(
    input,
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  ) catch {
    error => return Err("invalid snapshot JSON: \{error.to_string()}")
  }
  replay_snapshot_json(value)
}
