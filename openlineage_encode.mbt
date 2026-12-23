///|
fn existing_schema_fields_by_name(
  existing_fields : Array[Json],
) -> Map[String, Map[String, Json]] {
  let existing_by_name : Map[String, Map[String, Json]] = Map([])
  for candidate in existing_fields {
    if candidate is Object(candidate) {
      if candidate.get("name") is Some(String(name)) {
        existing_by_name.set(name, candidate)
      }
    }
  }
  existing_by_name
}

///|
priv enum EncodeSchemaFieldTask {
  EncodeSchemaField(SchemaField, Map[String, Json], Array[Json])
}

///|
fn encode_schema_field_values(
  fields : Array[SchemaField],
  existing_fields : Array[Json],
) -> Array[Json] {
  let existing_by_name = existing_schema_fields_by_name(existing_fields)
  let encoded : Array[Json] = []
  let tasks : Array[EncodeSchemaFieldTask] = []
  let mut index = fields.length() - 1
  while index >= 0 {
    let existing = match existing_by_name.get(fields[index].name) {
      Some(value) => value
      None => Map([])
    }
    tasks.push(EncodeSchemaField(fields[index], existing, encoded))
    index -= 1
  }
  while !tasks.is_empty() {
    match tasks.unsafe_pop() {
      EncodeSchemaField(field, existing, target) => {
        let object = clone_map(existing)
        object.set("name", Json::string(field.name))
        if field.data_type.is_empty() {
          match object.get("type") {
            Some(String(value)) =>
              if !value.is_empty() {
                object.remove("type")
              }
            _ => object.remove("type")
          }
        } else {
          object.set("type", Json::string(field.data_type))
        }
        match field.nullable {
          Some(value) => object.set("nullable", Json::boolean(value))
          None => object.remove("nullable")
        }
        if field.children.is_empty() {
          match object.get("fields") {
            Some(Array(_)) => object.set("fields", Json::array([]))
            _ => object.remove("fields")
          }
        } else {
          let existing_children = match object.get("fields") {
            Some(Array(value)) => value
            _ => []
          }
          let encoded_children : Array[Json] = []
          object.set("fields", Json::array(encoded_children))
          let children_by_name = existing_schema_fields_by_name(
            existing_children,
          )
          let mut child_index = field.children.length() - 1
          while child_index >= 0 {
            let child = field.children[child_index]
            let child_existing = match children_by_name.get(child.name) {
              Some(value) => value
              None => Map([])
            }
            tasks.push(
              EncodeSchemaField(child, child_existing, encoded_children),
            )
            child_index -= 1
          }
        }
        target.push(Json::object(object))
      }
    }
  }
  encoded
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
  let fields = encode_schema_field_values(dataset.schema, existing_fields)
  let facet = clone_map(existing_facet)
  match facet.get("_deleted") {
    Some(True) => facet.remove("_deleted")
    _ => ()
  }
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
  let active_schema_facet = match facets.get("schema") {
    Some(Object(value)) =>
      match value.get("_deleted") {
        Some(True) => false
        _ => true
      }
    _ => false
  }
  if !dataset.schema.is_empty() || active_schema_facet {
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
  if event.has_inputs || !event.inputs.is_empty() {
    object.set("inputs", Json::array(inputs))
  }
  if event.has_outputs || !event.outputs.is_empty() {
    object.set("outputs", Json::array(outputs))
  }
  Json::object(object)
}

///|
priv enum JsonStringifyTask {
  StringifyValue(Json)
  StringifyText(String)
}

///|
fn json_stringify_iterative(value : Json) -> String {
  let output = StringBuilder()
  let tasks : Array[JsonStringifyTask] = [StringifyValue(value)]
  while !tasks.is_empty() {
    match tasks.unsafe_pop() {
      StringifyText(text) => output.write(text)
      StringifyValue(current) =>
        match current {
          Array(values) => {
            output.write_char('[')
            tasks.push(StringifyText("]"))
            let mut index = values.length() - 1
            while index >= 0 {
              tasks.push(StringifyValue(values[index]))
              if index > 0 {
                tasks.push(StringifyText(","))
              }
              index -= 1
            }
          }
          Object(values) => {
            output.write_char('{')
            tasks.push(StringifyText("}"))
            let keys : Array[String] = []
            let children : Array[Json] = []
            for key, child in values {
              keys.push(key)
              children.push(child)
            }
            let mut index = keys.length() - 1
            while index >= 0 {
              tasks.push(StringifyValue(children[index]))
              tasks.push(StringifyText(":"))
              tasks.push(StringifyText(Json::string(keys[index]).stringify()))
              if index > 0 {
                tasks.push(StringifyText(","))
              }
              index -= 1
            }
          }
          scalar => output.write(scalar.stringify())
        }
    }
  }
  output.to_string()
}

///|
pub fn encode_run_event_text(event : LineageEvent) -> String {
  json_stringify_iterative(encode_run_event(event))
}
