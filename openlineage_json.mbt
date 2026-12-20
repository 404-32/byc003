///|
fn expect_object(
  value : Json,
  path : String,
) -> Result[Map[String, Json], String] {
  match value {
    Object(value) => Ok(value)
    _ => Err("\{path}: expected JSON object")
  }
}

///|
fn required(
  object : Map[String, Json],
  key : String,
  path : String,
) -> Result[Json, String] {
  match object.get(key) {
    Some(value) => Ok(value)
    None => Err("\{path}.\{key}: missing required field")
  }
}

///|
fn required_string(
  object : Map[String, Json],
  key : String,
  path : String,
) -> Result[String, String] {
  match required(object, key, path) {
    Err(message) => Err(message)
    Ok(value) =>
      match value {
        String(value) =>
          if value.is_empty() {
            Err("\{path}.\{key}: must not be empty")
          } else {
            Ok(value)
          }
        _ => Err("\{path}.\{key}: expected string")
      }
  }
}

///|
fn optional_array(
  object : Map[String, Json],
  key : String,
  path : String,
) -> Result[Array[Json], String] {
  match object.get(key) {
    None => Ok([])
    Some(Array(values)) => Ok(values)
    Some(_) => Err("\{path}.\{key}: expected array")
  }
}

///|
fn optional_object_map(
  object : Map[String, Json],
  key : String,
  path : String,
) -> Result[Map[String, Json], String] {
  match object.get(key) {
    None => Ok(Map([]))
    Some(value) => expect_object(value, "\{path}.\{key}")
  }
}

///|
fn clone_json(value : Json) -> Json {
  match value {
    Null => Json::null()
    True => Json::boolean(true)
    False => Json::boolean(false)
    Number(number, repr~) =>
      match repr {
        Some(value) => Json::number(number, repr=value)
        None => Json::number(number)
      }
    String(value) => Json::string(value)
    Array(values) => {
      let result = []
      for item in values {
        result.push(clone_json(item))
      }
      Json::array(result)
    }
    Object(values) => Json::object(clone_map(values))
  }
}

///|
fn clone_map(source : Map[String, Json]) -> Map[String, Json] {
  let result = Map([])
  for key, value in source {
    result.set(key, clone_json(value))
  }
  result
}

///|
fn extract_extensions(
  object : Map[String, Json],
  known : Array[String],
) -> Map[String, Json] {
  let result = Map([])
  for key, value in object {
    if !known.contains(key) {
      result.set(key, clone_json(value))
    }
  }
  result
}

///|
fn uri_is_ascii_alpha(unit : UInt16) -> Bool {
  (unit >= 65 && unit <= 90) || (unit >= 97 && unit <= 122)
}

///|
fn uri_is_ascii_digit(unit : UInt16) -> Bool {
  unit >= 48 && unit <= 57
}

///|
fn uri_is_ascii_hex(unit : UInt16) -> Bool {
  uri_is_ascii_digit(unit) ||
  (unit >= 65 && unit <= 70) ||
  (unit >= 97 && unit <= 102)
}

///|
fn uri_is_allowed_character(unit : UInt16) -> Bool {
  if uri_is_ascii_alpha(unit) || uri_is_ascii_digit(unit) {
    return true
  }
  // RFC 3986 unreserved, gen-delims, and sub-delims.
  match unit {
    33
    | 35
    | 36
    | 38
    | 39
    | 40
    | 41
    | 42
    | 43
    | 44
    | 45
    | 46
    | 47
    | 58
    | 59
    | 61
    | 63
    | 64
    | 91
    | 93
    | 95
    | 126 => true
    _ => false
  }
}

///|
/// RFC 3986 URI syntax guard for OpenLineage producer and facet URLs.
/// Accepts ASCII URIs with a valid scheme and well-formed percent escapes.
fn looks_like_uri(value : String) -> Bool {
  let units = value.code_units()
  if units.length() < 2 || !uri_is_ascii_alpha(units[0]) {
    return false
  }
  let mut index = 1
  while index < units.length() && units[index] != 58 {
    let unit = units[index]
    if !(uri_is_ascii_alpha(unit) ||
      uri_is_ascii_digit(unit) ||
      unit == 43 ||
      unit == 45 ||
      unit == 46) {
      return false
    }
    index += 1
  }
  if index >= units.length() || units[index] != 58 {
    return false
  }
  index += 1
  while index < units.length() {
    let unit = units[index]
    if unit == 37 {
      if index + 2 >= units.length() ||
        !uri_is_ascii_hex(units[index + 1]) ||
        !uri_is_ascii_hex(units[index + 2]) {
        return false
      }
      index += 3
    } else if uri_is_allowed_character(unit) {
      index += 1
    } else {
      return false
    }
  }
  true
}

///|
fn looks_like_uuid(value : String) -> Bool {
  if value.length() != 36 {
    return false
  }
  let units = value.code_units()
  let mut index = 0
  while index < 36 {
    let unit = units[index]
    let is_hyphen = index == 8 || index == 13 || index == 18 || index == 23
    if is_hyphen {
      if unit != 45 {
        return false
      }
    } else if !((unit >= 48 && unit <= 57) ||
      (unit >= 65 && unit <= 70) ||
      (unit >= 97 && unit <= 102)) {
      return false
    }
    index += 1
  }
  true
}

///|
fn validate_uri(
  object : Map[String, Json],
  key : String,
  path : String,
) -> Result[String, String] {
  match required_string(object, key, path) {
    Ok(value) =>
      if looks_like_uri(value) {
        Ok(value)
      } else {
        Err("\{path}.\{key}: expected URI")
      }
    Err(message) => Err(message)
  }
}

///|
fn validate_facets(
  facets : Map[String, Json],
  path : String,
  supports_deleted : Bool,
) -> Result[Unit, String] {
  for key, value in facets {
    let facet_path = "\{path}.\{key}"
    let facet = match expect_object(value, facet_path) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match validate_uri(facet, "_producer", facet_path) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    match validate_uri(facet, "_schemaURL", facet_path) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    if supports_deleted {
      match facet.get("_deleted") {
        None | Some(True) | Some(False) => ()
        Some(_) => return Err("\{facet_path}._deleted: expected boolean")
      }
    }
  }
  Ok(())
}

///|
fn decode_schema_fields(
  schema_facet : Map[String, Json],
  path : String,
) -> Result[Array[SchemaField], String] {
  let fields_json = match optional_array(schema_facet, "fields", path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  decode_schema_field_values(fields_json, "\{path}.fields")
}

///|
fn decode_schema_field_values(
  fields_json : Array[Json],
  path : String,
) -> Result[Array[SchemaField], String] {
  let fields : Array[SchemaField] = []
  let field_names : Map[String, Bool] = Map([])
  let mut index = 0
  while index < fields_json.length() {
    let field_path = "\{path}[\{index}]"
    let field = match expect_object(fields_json[index], field_path) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let field_name = match required_string(field, "name", field_path) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if field_names.get(field_name) is Some(_) {
      return Err("\{field_path}.name: duplicate field '\{field_name}'")
    }
    field_names.set(field_name, true)
    let data_type = match field.get("type") {
      None => ""
      Some(String(value)) => value
      Some(_) => return Err("\{field_path}.type: expected string")
    }
    match field.get("description") {
      None => ()
      Some(String(_)) => ()
      Some(_) => return Err("\{field_path}.description: expected string")
    }
    match field.get("ordinal_position") {
      None => ()
      Some(value) =>
        if !json_number_is_exact_integer(value) {
          return Err("\{field_path}.ordinal_position: expected integer")
        }
    }
    let nullable = match field.get("nullable") {
      None => None
      Some(True) => Some(true)
      Some(False) => Some(false)
      Some(_) => return Err("\{field_path}.nullable: expected boolean")
    }
    let children = match field.get("fields") {
      None => []
      Some(Array(values)) =>
        match decode_schema_field_values(values, "\{field_path}.fields") {
          Ok(value) => value
          Err(message) => return Err(message)
        }
      Some(_) => return Err("\{field_path}.fields: expected array")
    }
    fields.push({ name: field_name, data_type, nullable, children, })
    index += 1
  }
  Ok(fields)
}

///|
pub fn decode_dataset(
  value : Json,
  path : String,
) -> Result[DatasetRef, String] {
  let object = match expect_object(value, path) {
    Ok(object) => object
    Err(message) => return Err(message)
  }
  let namespace_id = match required_string(object, "namespace", path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let name = match required_string(object, "name", path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let facets = match optional_object_map(object, "facets", path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let input_facets = match optional_object_map(object, "inputFacets", path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let output_facets = match optional_object_map(object, "outputFacets", path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  for
    check in [
      ("facets", facets, true),
      ("inputFacets", input_facets, false),
      ("outputFacets", output_facets, false),
    ] {
    match validate_facets(check.1, "\{path}.\{check.0}", check.2) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  let schema = match facets.get("schema") {
    None => []
    Some(schema_json) => {
      let schema_path = "\{path}.facets.schema"
      let schema_facet = match expect_object(schema_json, schema_path) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      let schema_facet_url = match
        required_string(schema_facet, "_schemaURL", schema_path) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if schema_facet_url != SCHEMA_DATASET_FACET_SCHEMA_URL {
        return Err(
          "\{schema_path}._schemaURL: unsupported SchemaDatasetFacet version",
        )
      }
      let decoded_fields = match
        decode_schema_fields(schema_facet, schema_path) {
        Ok(value) => value
        Err(message) => return Err(message)
      }
      if schema_facet.get("_deleted") is Some(True) {
        []
      } else {
        decoded_fields
      }
    }
  }
  let result = DatasetRef::with_facets(
    DatasetId::new(namespace_id, name),
    schema,
    facets,
    input_facets,
    output_facets,
  )
  result.has_facets = object.contains("facets")
  result.has_input_facets = object.contains("inputFacets")
  result.has_output_facets = object.contains("outputFacets")
  let extensions = extract_extensions(object, [
    "namespace", "name", "facets", "inputFacets", "outputFacets",
  ])
  for key, extension in extensions {
    result.extensions.set(key, extension)
  }
  Ok(result)
}

///|
fn decode_datasets(
  values : Array[Json],
  path : String,
) -> Result[Array[DatasetRef], String] {
  let datasets = []
  let mut index = 0
  while index < values.length() {
    match decode_dataset(values[index], "\{path}[\{index}]") {
      Ok(value) => datasets.push(value)
      Err(message) => return Err(message)
    }
    index += 1
  }
  Ok(datasets)
}

///|
pub fn decode_run_event(value : Json) -> Result[LineageEvent, String] {
  let object = match expect_object(value, "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if object.contains("dataset") {
    return Err("$: event cannot contain both run and dataset")
  }
  let event_type = match required_string(object, "eventType", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let state = match RunState::parse(event_type) {
    Some(value) => value
    None =>
      return Err(
        "$.eventType: expected START, RUNNING, COMPLETE, ABORT, FAIL or OTHER",
      )
  }
  let event_time = match required_string(object, "eventTime", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if parse_event_time(event_time) is Invalid {
    return Err("$.eventTime: expected RFC 3339 date-time")
  }
  let producer = match validate_uri(object, "producer", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let schema_url = match validate_uri(object, "schemaURL", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if schema_url != RUN_EVENT_SCHEMA_URL {
    return Err("$.schemaURL: unsupported OpenLineage RunEvent version")
  }
  let run_object = match required(object, "run", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let run_object = match expect_object(run_object, "$.run") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let run_id = match required_string(run_object, "runId", "$.run") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !looks_like_uuid(run_id) {
    return Err("$.run.runId: expected UUID")
  }
  let run_facets = match optional_object_map(run_object, "facets", "$.run") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match validate_facets(run_facets, "$.run.facets", false) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let job_object = match required(object, "job", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let job_object = match expect_object(job_object, "$.job") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let job_namespace = match required_string(job_object, "namespace", "$.job") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let job_name = match required_string(job_object, "name", "$.job") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let job_facets = match optional_object_map(job_object, "facets", "$.job") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match validate_facets(job_facets, "$.job.facets", true) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let inputs_json = match optional_array(object, "inputs", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let outputs_json = match optional_array(object, "outputs", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let inputs = match decode_datasets(inputs_json, "$.inputs") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let outputs = match decode_datasets(outputs_json, "$.outputs") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let event = LineageEvent::with_facets(
    event_time,
    producer,
    schema_url,
    state,
    run_id,
    JobId::new(job_namespace, job_name),
    run_facets,
    job_facets,
    inputs,
    outputs,
  )
  event.has_run_facets = run_object.contains("facets")
  event.has_job_facets = job_object.contains("facets")
  event.has_inputs = object.contains("inputs")
  event.has_outputs = object.contains("outputs")
  let extensions = extract_extensions(object, [
    "eventType", "eventTime", "producer", "schemaURL", "run", "job", "inputs", "outputs",
  ])
  for key, extension in extensions {
    event.extensions.set(key, extension)
  }
  let run_extensions = extract_extensions(run_object, ["runId", "facets"])
  for key, extension in run_extensions {
    event.run_extensions.set(key, extension)
  }
  let job_extensions = extract_extensions(job_object, [
    "namespace", "name", "facets",
  ])
  for key, extension in job_extensions {
    event.job_extensions.set(key, extension)
  }
  Ok(event)
}

///|
pub fn decode_run_event_text(
  input : StringView,
) -> Result[LineageEvent, String] {
  match validate_json_nesting(input) {
    Ok(_) => ()
    Err(message) => return Err("invalid JSON: \{message}")
  }
  let value = @json.parse(
    input,
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  ) catch {
    error => return Err("invalid JSON: \{error.to_string()}")
  }
  decode_run_event(value)
}

///|
fn encoded_schema_field(
  field : SchemaField,
  existing : Map[String, Json],
) -> Json {
  let object = clone_map(existing)
  object.set("name", Json::string(field.name))
  if field.data_type.is_empty() {
    object.remove("type")
  } else {
    object.set("type", Json::string(field.data_type))
  }
  match field.nullable {
    Some(value) => object.set("nullable", Json::boolean(value))
    None => object.remove("nullable")
  }
  Json::object(object)
}

///|
fn encode_schema_facet(dataset : DatasetRef, producer : String) -> Json {
  let existing_facet = match dataset.facets.get("schema") {
    Some(Object(value)) => value
    _ => Map([])
  }
  let existing_fields = match existing_facet.get("fields") {
    Some(Array(value)) => value
    _ => []
  }
  let existing_by_name : Map[String, Map[String, Json]] = Map([])
  for candidate in existing_fields {
    if candidate is Object(candidate) {
      if candidate.get("name") is Some(String(name)) {
        existing_by_name.set(name, candidate)
      }
    }
  }
  let fields : Array[Json] = []
  for field in dataset.schema {
    let existing = match existing_by_name.get(field.name) {
      Some(value) => value
      None => Map([])
    }
    fields.push(encoded_schema_field(field, existing))
  }
  let facet = clone_map(existing_facet)
  if !facet.contains("_producer") {
    facet.set("_producer", Json::string(producer))
  }
  if !facet.contains("_schemaURL") {
    facet.set("_schemaURL", Json::string(SCHEMA_DATASET_FACET_SCHEMA_URL))
  }
  facet.set("fields", Json::array(fields))
  Json::object(facet)
}

///|
pub fn encode_dataset(dataset : DatasetRef, producer : String) -> Json {
  let object = clone_map(dataset.extensions)
  object.set("namespace", Json::string(dataset.id.namespace_id))
  object.set("name", Json::string(dataset.id.name))
  let facets = clone_map(dataset.facets)
  if !dataset.schema.is_empty() {
    facets.set("schema", encode_schema_facet(dataset, producer))
  }
  if dataset.has_facets || !facets.is_empty() {
    object.set("facets", Json::object(facets))
  }
  let input_facets = clone_map(dataset.input_facets)
  if dataset.has_input_facets || !dataset.input_facets.is_empty() {
    object.set("inputFacets", Json::object(input_facets))
  }
  let output_facets = clone_map(dataset.output_facets)
  if dataset.has_output_facets || !dataset.output_facets.is_empty() {
    object.set("outputFacets", Json::object(output_facets))
  }
  Json::object(object)
}

///|
pub fn encode_run_event(event : LineageEvent) -> Json {
  let inputs = []
  for input in event.inputs {
    inputs.push(encode_dataset(input, event.producer))
  }
  let outputs = []
  for output in event.outputs {
    outputs.push(encode_dataset(output, event.producer))
  }
  let run = clone_map(event.run_extensions)
  run.set("runId", Json::string(event.run_id))
  let run_facets = clone_map(event.run_facets)
  if event.has_run_facets || !event.run_facets.is_empty() {
    run.set("facets", Json::object(run_facets))
  }
  let job = clone_map(event.job_extensions)
  job.set("namespace", Json::string(event.job.namespace_id))
  job.set("name", Json::string(event.job.name))
  let job_facets = clone_map(event.job_facets)
  if event.has_job_facets || !event.job_facets.is_empty() {
    job.set("facets", Json::object(job_facets))
  }
  let object = clone_map(event.extensions)
  object.set("eventType", Json::string(event.state.event_type()))
  object.set("eventTime", Json::string(event.event_time))
  object.set("producer", Json::string(event.producer))
  object.set("schemaURL", Json::string(event.schema_url))
  object.set("run", Json::object(run))
  object.set("job", Json::object(job))
  if event.has_inputs {
    object.set("inputs", Json::array(inputs))
  }
  if event.has_outputs {
    object.set("outputs", Json::array(outputs))
  }
  Json::object(object)
}

///|
pub fn encode_run_event_text(event : LineageEvent) -> String {
  encode_run_event(event).stringify()
}
