///|
pub const DATASET_EVENT_SCHEMA_URL = "https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/DatasetEvent"

///|
pub const JOB_EVENT_SCHEMA_URL = "https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/JobEvent"

///|
#derive(Eq, @debug.Debug)
pub struct DatasetEvent {
  event_time : String
  producer : String
  schema_url : String
  dataset : DatasetRef
  extensions : Map[String, Json]
}

///|
#derive(Eq, @debug.Debug)
pub struct JobEvent {
  event_time : String
  producer : String
  schema_url : String
  job : JobId
  job_facets : Map[String, Json]
  inputs : Array[DatasetRef]
  outputs : Array[DatasetRef]
  extensions : Map[String, Json]
  job_extensions : Map[String, Json]
  has_job_facets : Bool
  has_inputs : Bool
  has_outputs : Bool
}

///|
#derive(Eq, @debug.Debug)
pub(all) enum OpenLineageEvent {
  Run(LineageEvent)
  Dataset(DatasetEvent)
  Job(JobEvent)
}

///|
pub fn OpenLineageEvent::event_time(self : OpenLineageEvent) -> String {
  match self {
    Run(event) => event.event_time
    Dataset(event) => event.event_time
    Job(event) => event.event_time
  }
}

///|
fn decode_base_event(
  object : Map[String, Json],
  expected_schema_url : String,
  path : String,
) -> Result[(String, String, String), String] {
  let event_time = match required_string(object, "eventTime", path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if parse_event_time(event_time) is Invalid {
    return Err("\{path}.eventTime: expected RFC 3339 date-time")
  }
  let producer = match validate_uri(object, "producer", path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let schema_url = match validate_uri(object, "schemaURL", path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if schema_url != expected_schema_url {
    return Err("\{path}.schemaURL: unsupported event schema version")
  }
  Ok((event_time, producer, schema_url))
}

///|
pub fn decode_dataset_event(value : Json) -> Result[DatasetEvent, String] {
  match validate_json_value_nesting_limit(value, MAX_JSON_NESTING_DEPTH) {
    Ok(_) => ()
    Err(message) => return Err("$: \{message}")
  }
  let object = match expect_object(value, "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let (event_time, producer, schema_url) = match
    decode_base_event(object, DATASET_EVENT_SCHEMA_URL, "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if object.contains("run") || object.contains("job") {
    return Err("$.dataset: DatasetEvent must not contain run or job")
  }
  let dataset_json = match required(object, "dataset", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let dataset = match decode_dataset(dataset_json, "$.dataset") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  Ok({
    event_time,
    producer,
    schema_url,
    dataset,
    extensions: extract_extensions(object, [
      "eventTime", "producer", "schemaURL", "dataset",
    ]),
  })
}

///|
pub fn decode_job_event(value : Json) -> Result[JobEvent, String] {
  match validate_json_value_nesting_limit(value, MAX_JSON_NESTING_DEPTH) {
    Ok(_) => ()
    Err(message) => return Err("$: \{message}")
  }
  let object = match expect_object(value, "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let (event_time, producer, schema_url) = match
    decode_base_event(object, JOB_EVENT_SCHEMA_URL, "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if object.contains("run") || object.contains("dataset") {
    return Err("$.job: JobEvent must not contain run or dataset")
  }
  let job_json = match required(object, "job", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let job_object = match expect_object(job_json, "$.job") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let namespace_id = match required_string(job_object, "namespace", "$.job") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let name = match required_string(job_object, "name", "$.job") {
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
  let job_facets = clone_map(job_facets)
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
  Ok({
    event_time,
    producer,
    schema_url,
    job: JobId::new(namespace_id, name),
    job_facets,
    inputs,
    outputs,
    extensions: extract_extensions(object, [
      "eventTime", "producer", "schemaURL", "job", "inputs", "outputs",
    ]),
    job_extensions: extract_extensions(job_object, [
      "namespace", "name", "facets",
    ]),
    has_job_facets: job_object.contains("facets"),
    has_inputs: object.contains("inputs"),
    has_outputs: object.contains("outputs"),
  })
}

///|
pub fn decode_openlineage_event(
  value : Json,
) -> Result[OpenLineageEvent, String] {
  match validate_json_value_nesting_limit(value, MAX_JSON_NESTING_DEPTH) {
    Ok(_) => ()
    Err(message) => return Err("$: \{message}")
  }
  let object = match expect_object(value, "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if object.contains("run") && object.contains("dataset") {
    return Err("$: event cannot contain both run and dataset")
  }
  match object.get("schemaURL") {
    Some(String(url)) =>
      if url == RUN_EVENT_SCHEMA_URL {
        return match decode_run_event(value) {
          Ok(event) => Ok(Run(event))
          Err(message) => Err(message)
        }
      } else if url == JOB_EVENT_SCHEMA_URL {
        return match decode_job_event(value) {
          Ok(event) => Ok(Job(event))
          Err(message) => Err(message)
        }
      } else if url == DATASET_EVENT_SCHEMA_URL {
        return match decode_dataset_event(value) {
          Ok(event) => Ok(Dataset(event))
          Err(message) => Err(message)
        }
      }
    _ => ()
  }
  if object.contains("run") {
    match decode_run_event(value) {
      Ok(event) => Ok(Run(event))
      Err(message) => Err(message)
    }
  } else if object.contains("job") {
    match decode_job_event(value) {
      Ok(event) => Ok(Job(event))
      Err(message) => Err(message)
    }
  } else if object.contains("dataset") {
    match decode_dataset_event(value) {
      Ok(event) => Ok(Dataset(event))
      Err(message) => Err(message)
    }
  } else {
    Err("$: event must contain run, job, or dataset")
  }
}

///|
pub fn decode_openlineage_event_text(
  input : StringView,
) -> Result[OpenLineageEvent, String] {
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
  decode_openlineage_event(value)
}

///|
pub fn encode_dataset_event(event : DatasetEvent) -> Json {
  let object = clone_map(event.extensions)
  object.set("eventTime", Json::string(event.event_time))
  object.set("producer", Json::string(event.producer))
  object.set("schemaURL", Json::string(event.schema_url))
  object.set("dataset", encode_dataset(event.dataset, event.producer))
  Json::object(object)
}

///|
pub fn encode_job_event(event : JobEvent) -> Json {
  let job = clone_map(event.job_extensions)
  job.set("namespace", Json::string(event.job.namespace_id))
  job.set("name", Json::string(event.job.name))
  let job_facets = clone_map(event.job_facets)
  if event.has_job_facets || !event.job_facets.is_empty() {
    job.set("facets", Json::object(job_facets))
  }
  let inputs = []
  for input in event.inputs {
    inputs.push(encode_dataset(input, event.producer))
  }
  let outputs = []
  for output in event.outputs {
    outputs.push(encode_dataset(output, event.producer))
  }
  let object = clone_map(event.extensions)
  object.set("eventTime", Json::string(event.event_time))
  object.set("producer", Json::string(event.producer))
  object.set("schemaURL", Json::string(event.schema_url))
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
pub fn encode_openlineage_event(event : OpenLineageEvent) -> Json {
  match event {
    Run(event) => encode_run_event(event)
    Dataset(event) => encode_dataset_event(event)
    Job(event) => encode_job_event(event)
  }
}

///|
pub fn encode_openlineage_event_text(event : OpenLineageEvent) -> String {
  json_stringify_iterative(encode_openlineage_event(event))
}
