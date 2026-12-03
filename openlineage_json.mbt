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
fn required_array(
  object : Map[String, Json],
  key : String,
  path : String,
) -> Result[Array[Json], String] {
  match required(object, key, path) {
    Err(message) => Err(message)
    Ok(Array(values)) => Ok(values)
    Ok(_) => Err("\{path}.\{key}: expected array")
  }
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
  let id = DatasetId::new(namespace_id, name)
  let facets_json = match object.get("facets") {
    None => return Ok(DatasetRef::new(id))
    Some(value) => value
  }
  let facets = match expect_object(facets_json, "\{path}.facets") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let schema_json = match facets.get("schema") {
    None => return Ok(DatasetRef::new(id))
    Some(value) => value
  }
  let schema_object = match
    expect_object(schema_json, "\{path}.facets.schema") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let fields_json = match
    required_array(schema_object, "fields", "\{path}.facets.schema") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let fields = []
  let mut index = 0
  while index < fields_json.length() {
    let field_path = "\{path}.facets.schema.fields[\{index}]"
    let field = match expect_object(fields_json[index], field_path) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let field_name = match required_string(field, "name", field_path) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let data_type = match required_string(field, "type", field_path) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    let nullable = match field.get("nullable") {
      None => false
      Some(True) => true
      Some(False) => false
      Some(_) => return Err("\{field_path}.nullable: expected boolean")
    }
    fields.push(SchemaField::new(field_name, data_type, nullable))
    index += 1
  }
  Ok(DatasetRef::with_schema(id, fields))
}

///|
pub fn decode_run_event(value : Json) -> Result[LineageEvent, String] {
  let object = match expect_object(value, "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let event_type = match required_string(object, "eventType", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let state = match RunState::parse(event_type) {
    Some(value) => value
    None => return Err("$.eventType: unsupported empty state")
  }
  let event_time = match required_string(object, "eventTime", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let producer = match required_string(object, "producer", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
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
  let inputs_json = match required_array(object, "inputs", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let outputs_json = match required_array(object, "outputs", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let inputs = []
  let mut index = 0
  while index < inputs_json.length() {
    match decode_dataset(inputs_json[index], "$.inputs[\{index}]") {
      Ok(value) => inputs.push(value)
      Err(message) => return Err(message)
    }
    index += 1
  }
  let outputs = []
  index = 0
  while index < outputs_json.length() {
    match decode_dataset(outputs_json[index], "$.outputs[\{index}]") {
      Ok(value) => outputs.push(value)
      Err(message) => return Err(message)
    }
    index += 1
  }
  Ok(
    LineageEvent::new(
      event_time,
      producer,
      state,
      run_id,
      JobId::new(job_namespace, job_name),
      inputs,
      outputs,
    ),
  )
}

///|
pub fn decode_run_event_text(
  input : StringView,
) -> Result[LineageEvent, String] {
  let value = @json.parse(input, reject_duplicate_keys=true) catch {
    error => return Err("invalid JSON: \{error.to_string()}")
  }
  decode_run_event(value)
}

///|
pub fn encode_dataset(dataset : DatasetRef) -> Json {
  let object = {
    "namespace": Json::string(dataset.id.namespace_id),
    "name": Json::string(dataset.id.name),
  }
  if !dataset.schema.is_empty() {
    let fields : Array[Json] = []
    for field in dataset.schema {
      fields.push(
        Json::object({
          "name": Json::string(field.name),
          "type": Json::string(field.data_type),
          "nullable": Json::boolean(field.nullable),
        }),
      )
    }
    object.set(
      "facets",
      Json::object({ "schema": Json::object({ "fields": Json::array(fields) }) }),
    )
  }
  Json::object(object)
}

///|
pub fn encode_run_event(event : LineageEvent) -> Json {
  let inputs = []
  for input in event.inputs {
    inputs.push(encode_dataset(input))
  }
  let outputs = []
  for output in event.outputs {
    outputs.push(encode_dataset(output))
  }
  Json::object({
    "eventType": Json::string(event.state.event_type()),
    "eventTime": Json::string(event.event_time),
    "producer": Json::string(event.producer),
    "run": Json::object({ "runId": Json::string(event.run_id) }),
    "job": Json::object({
      "namespace": Json::string(event.job.namespace_id),
      "name": Json::string(event.job.name),
    }),
    "inputs": Json::array(inputs),
    "outputs": Json::array(outputs),
  })
}

///|
pub fn encode_run_event_text(event : LineageEvent) -> String {
  encode_run_event(event).stringify()
}
