///|
fn identity_quoted_component(value : String) -> String {
  let output = StringBuilder()
  output.write_char('"')
  for char in value {
    match char {
      '\\' => output.write("\\\\")
      '"' => output.write("\\\"")
      _ => output.write_char(char)
    }
  }
  output.write_char('"')
  output.to_string()
}

///|
fn identity_dataset_label(value : @moonlineage.DatasetId) -> String {
  "namespace=\{identity_quoted_component(value.namespace_id())} · name=\{identity_quoted_component(value.name())}"
}

///|
fn identity_job_label(value : @moonlineage.JobId) -> String {
  "namespace=\{identity_quoted_component(value.namespace_id())} · name=\{identity_quoted_component(value.name())}"
}

///|
fn print_dataset_list(
  title : String,
  values : Array[@moonlineage.DatasetId],
) -> Unit {
  println("\{title}: \{values.length()}")
  for value in values {
    println("  - \{cli_label(identity_dataset_label(value))}")
  }
}

///|
fn print_job_list(title : String, values : Array[@moonlineage.JobId]) -> Unit {
  println("\{title}: \{values.length()}")
  for value in values {
    println("  - \{cli_label(identity_job_label(value))}")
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
      "lineage query failed: dataset not found: \{cli_label(identity_dataset_label(target))}",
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
