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
  match validate_json_value_nesting_limit(value, MAX_JSON_NESTING_DEPTH) {
    Ok(_) => ()
    Err(message) => return Err("\{path}: \{message}")
  }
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
  match validate_json_value_nesting_limit(value, MAX_JSON_NESTING_DEPTH) {
    Ok(_) => ()
    Err(message) => return Err("$: \{message}")
  }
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
