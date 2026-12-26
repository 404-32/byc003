///|
fn normalize_run_event(event : LineageEvent) -> Result[LineageEvent, String] {
  if parse_event_time(event.event_time) is Invalid ||
    !lineage_event_within_encoded_depth(event) {
    return Err("invalid or over-depth RunEvent")
  }
  decode_run_event(encode_run_event(event))
}

///|
fn LineageGraph::apply_run_event_checked(
  self : LineageGraph,
  event : LineageEvent,
) -> Result[Bool, String] {
  let event = match normalize_run_event(event) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let lookup_source = Run(event)
  let source_key = source_event_bucket_key(lookup_source)
  if contains_source_event(self, lookup_source, source_key) {
    return Ok(false)
  }
  let existing_run = find_run_any(self, event.run_id)
  if existing_run >= 0 && self.runs[existing_run].job != event.job {
    return Err(
      "runId is already associated with another job; RFC 9562 run identities are global",
    )
  }
  let source_event = Run(event)
  let ingestion_order = self.next_event_order
  self.next_event_order += 1
  self.events.push(event)
  record_source_event(self, source_event, source_key)
  self.loaded_event_count += 1
  update_run_state(self, event, ingestion_order)
  let job_index = find_job(self, event.job)
  if job_index >= 0 {
    let record = self.jobs[job_index]
    for input in event.inputs {
      add_unique_dataset_id(record.inputs, record.input_indices, input.id)
      add_unique_dataset(self, input.id)
      register_job_edge(self.input_jobs, input.id, job_index)
    }
    for output in event.outputs {
      add_unique_dataset_id(record.outputs, record.output_indices, output.id)
      add_unique_dataset(self, output.id)
      register_job_edge(self.output_jobs, output.id, job_index)
    }
    add_unique_run_id(record, event.run_id)
    record.last_ingested_state = event.state
  } else {
    let inputs = []
    let input_indices : Map[String, Bool] = Map([])
    for input in event.inputs {
      add_unique_dataset_id(inputs, input_indices, input.id)
      add_unique_dataset(self, input.id)
    }
    let outputs = []
    let output_indices : Map[String, Bool] = Map([])
    for output in event.outputs {
      add_unique_dataset_id(outputs, output_indices, output.id)
      add_unique_dataset(self, output.id)
    }
    let run_ids = [event.run_id]
    let run_indices : Map[String, Bool] = Map([])
    run_indices.set(canonical_run_id(event.run_id), true)
    let new_job_index = self.jobs.length()
    self.jobs.push({
      id: event.job,
      inputs,
      outputs,
      input_indices,
      output_indices,
      run_ids,
      run_indices,
      last_ingested_state: event.state,
    })
    self.job_indices.set(job_lookup_key(event.job), new_job_index)
    for input in inputs {
      register_job_edge(self.input_jobs, input, new_job_index)
    }
    for output in outputs {
      register_job_edge(self.output_jobs, output, new_job_index)
    }
  }
  Ok(true)
}

///|
pub fn LineageGraph::apply(self : LineageGraph, event : LineageEvent) -> Bool {
  match self.apply_run_event_checked(event) {
    Ok(accepted) => accepted
    Err(_) => false
  }
}

///|
fn normalize_job_event(event : JobEvent) -> Result[JobEvent, String] {
  if parse_event_time(event.event_time) is Invalid ||
    !job_event_within_encoded_depth(event) {
    return Err("invalid or over-depth JobEvent")
  }
  decode_job_event(encode_job_event(event))
}

///|
fn LineageGraph::apply_job_event_checked(
  self : LineageGraph,
  event : JobEvent,
) -> Result[Bool, String] {
  let event = match normalize_job_event(event) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let lookup_source = Job(event)
  let source_key = source_event_bucket_key(lookup_source)
  if contains_source_event(self, lookup_source, source_key) {
    return Ok(false)
  }
  let source_event = Job(event)
  record_source_event(self, source_event, source_key)
  self.loaded_event_count += 1
  let job_index = find_job(self, event.job)
  if job_index >= 0 {
    let record = self.jobs[job_index]
    for input in event.inputs {
      add_unique_dataset_id(record.inputs, record.input_indices, input.id)
      add_unique_dataset(self, input.id)
      register_job_edge(self.input_jobs, input.id, job_index)
    }
    for output in event.outputs {
      add_unique_dataset_id(record.outputs, record.output_indices, output.id)
      add_unique_dataset(self, output.id)
      register_job_edge(self.output_jobs, output.id, job_index)
    }
  } else {
    let inputs = []
    let input_indices : Map[String, Bool] = Map([])
    for input in event.inputs {
      add_unique_dataset_id(inputs, input_indices, input.id)
      add_unique_dataset(self, input.id)
    }
    let outputs = []
    let output_indices : Map[String, Bool] = Map([])
    for output in event.outputs {
      add_unique_dataset_id(outputs, output_indices, output.id)
      add_unique_dataset(self, output.id)
    }
    let new_job_index = self.jobs.length()
    self.jobs.push({
      id: event.job,
      inputs,
      outputs,
      input_indices,
      output_indices,
      run_ids: [],
      run_indices: Map([]),
      last_ingested_state: Other,
    })
    self.job_indices.set(job_lookup_key(event.job), new_job_index)
    for input in inputs {
      register_job_edge(self.input_jobs, input, new_job_index)
    }
    for output in outputs {
      register_job_edge(self.output_jobs, output, new_job_index)
    }
  }
  Ok(true)
}

///|
pub fn LineageGraph::apply_job_event(
  self : LineageGraph,
  event : JobEvent,
) -> Unit {
  ignore(self.apply_job_event_checked(event))
}

///|
fn normalize_dataset_event(
  event : DatasetEvent,
) -> Result[DatasetEvent, String] {
  if parse_event_time(event.event_time) is Invalid ||
    !dataset_event_within_encoded_depth(event) {
    return Err("invalid or over-depth DatasetEvent")
  }
  decode_dataset_event(encode_dataset_event(event))
}

///|
fn LineageGraph::apply_dataset_event_checked(
  self : LineageGraph,
  event : DatasetEvent,
) -> Result[Bool, String] {
  let event = match normalize_dataset_event(event) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let lookup_source = Dataset(event)
  let source_key = source_event_bucket_key(lookup_source)
  if contains_source_event(self, lookup_source, source_key) {
    return Ok(false)
  }
  let source_event = Dataset(event)
  record_source_event(self, source_event, source_key)
  self.loaded_event_count += 1
  add_unique_dataset(self, event.dataset.id)
  Ok(true)
}

///|
pub fn LineageGraph::apply_dataset_event(
  self : LineageGraph,
  event : DatasetEvent,
) -> Unit {
  ignore(self.apply_dataset_event_checked(event))
}

///|
pub fn LineageGraph::apply_openlineage_event(
  self : LineageGraph,
  event : OpenLineageEvent,
) -> Unit {
  ignore(self.apply_openlineage_event_checked(event))
}

///|
/// Applies one normalized event and distinguishes idempotent duplicates from
/// invalid cross-event identities. `Ok(false)` means the exact source event was
/// already present; `Err` means it was rejected without mutating graph state.
pub fn LineageGraph::apply_openlineage_event_checked(
  self : LineageGraph,
  event : OpenLineageEvent,
) -> Result[Bool, String] {
  match event {
    Run(event) => self.apply_run_event_checked(event)
    Job(event) => self.apply_job_event_checked(event)
    Dataset(event) => self.apply_dataset_event_checked(event)
  }
}
