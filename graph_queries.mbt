///|
pub fn LineageGraph::run_status(
  self : LineageGraph,
  run_id : String,
  job : JobId,
) -> RunStatus? {
  let index = find_run(self, run_id, job)
  if index < 0 {
    None
  } else {
    let run = self.runs[index]
    Some({
      run_id: run.run_id,
      job: run.job,
      latest_event_time: run.latest_event_time,
      latest_event_type: run.latest_event_type,
      lifecycle_state: run.lifecycle_state,
    })
  }
}

///|
pub fn LineageGraph::job_status(self : LineageGraph, job : JobId) -> JobStatus? {
  let job_index = find_job(self, job)
  if job_index < 0 {
    return None
  }
  let mut current : RunRecord? = None
  let mut active_runs = 0
  for run_id in self.jobs[job_index].run_ids {
    let run_index = find_run(self, run_id, job)
    if run_index >= 0 {
      let run = self.runs[run_index]
      if run.lifecycle_state == Active {
        active_runs += 1
      }
      let replace = match current {
        None => true
        Some(value) => !run_record_precedes_record(run, value)
      }
      if replace {
        current = Some(run)
      }
    }
  }
  match current {
    None =>
      Some({
        job,
        current_run_id: None,
        latest_event_time: None,
        latest_event_type: None,
        lifecycle_state: Unknown,
        active_runs: 0,
      })
    Some(run) =>
      Some({
        job,
        current_run_id: Some(run.run_id),
        latest_event_time: Some(run.latest_event_time),
        latest_event_type: Some(run.latest_event_type),
        lifecycle_state: run.lifecycle_state,
        active_runs,
      })
  }
}

///|
pub fn LineageGraph::ingest(
  self : LineageGraph,
  events : Array[LineageEvent],
) -> Int32 {
  let mut accepted = 0
  for event in events {
    if self.apply(event) {
      accepted += 1
    }
  }
  accepted
}

///|
pub fn LineageGraph::event_count(self : LineageGraph) -> Int32 {
  self.events.length()
}

///|
pub fn LineageGraph::loaded_event_count(self : LineageGraph) -> Int32 {
  self.loaded_event_count
}

///|
pub fn LineageGraph::source_events(
  self : LineageGraph,
) -> Array[OpenLineageEvent] {
  let result = []
  for event in self.source_events {
    result.push(clone_openlineage_event(event))
  }
  result
}

///|
pub fn LineageGraph::job_count(self : LineageGraph) -> Int32 {
  self.jobs.length()
}

///|
pub fn LineageGraph::dataset_count(self : LineageGraph) -> Int32 {
  self.datasets.length()
}

///|
/// Returns true when the graph has observed the dataset through a RunEvent,
/// JobEvent, or DatasetEvent.
pub fn LineageGraph::contains_dataset(
  self : LineageGraph,
  dataset : DatasetId,
) -> Bool {
  self.dataset_indices.get(dataset_lookup_key(dataset)) is Some(_)
}

///|
fn direct_datasets(
  graph : LineageGraph,
  dataset : DatasetId,
  downstream : Bool,
) -> Array[DatasetId] {
  let result = []
  let seen = Map([])
  let key = dataset_lookup_key(dataset)
  let indices = if downstream {
    graph.input_jobs.get(key)
  } else {
    graph.output_jobs.get(key)
  }
  match indices {
    Some(indices) =>
      for job_index in indices {
        let job = graph.jobs[job_index]
        let candidates = if downstream { job.outputs } else { job.inputs }
        for candidate in candidates {
          let candidate_key = dataset_lookup_key(candidate)
          if seen.get(candidate_key) is None {
            seen.set(candidate_key, true)
            result.push(candidate)
          }
        }
      }
    None => ()
  }
  result
}

///|
fn transitive_datasets(
  graph : LineageGraph,
  dataset : DatasetId,
  downstream : Bool,
) -> Array[DatasetId] {
  let visited = Map([])
  visited.set(dataset_lookup_key(dataset), true)
  let result = []
  let mut frontier = [dataset]
  while !frontier.is_empty() {
    let next = []
    for current in frontier {
      for candidate in direct_datasets(graph, current, downstream) {
        let key = dataset_lookup_key(candidate)
        if visited.get(key) is None {
          visited.set(key, true)
          result.push(candidate)
          next.push(candidate)
        }
      }
    }
    frontier = next
  }
  result
}

///|
pub fn LineageGraph::direct_upstream_datasets(
  self : LineageGraph,
  dataset : DatasetId,
) -> Array[DatasetId] {
  direct_datasets(self, dataset, false)
}

///|
pub fn LineageGraph::direct_downstream_datasets(
  self : LineageGraph,
  dataset : DatasetId,
) -> Array[DatasetId] {
  direct_datasets(self, dataset, true)
}

///|
pub fn LineageGraph::upstream_datasets(
  self : LineageGraph,
  dataset : DatasetId,
) -> Array[DatasetId] {
  transitive_datasets(self, dataset, false)
}

///|
pub fn LineageGraph::downstream_datasets(
  self : LineageGraph,
  dataset : DatasetId,
) -> Array[DatasetId] {
  transitive_datasets(self, dataset, true)
}

///|
fn affected_jobs(
  graph : LineageGraph,
  dataset : DatasetId,
  downstream : Bool,
) -> Array[JobId] {
  let affected_datasets = transitive_datasets(graph, dataset, downstream)
  let affected = Map([])
  affected.set(dataset_lookup_key(dataset), true)
  for value in affected_datasets {
    affected.set(dataset_lookup_key(value), true)
  }
  let result = []
  for job in graph.jobs {
    let mut matched = false
    if downstream {
      for input in job.inputs {
        if affected.contains(dataset_lookup_key(input)) {
          matched = true
        }
      }
    } else {
      for output in job.outputs {
        if affected.contains(dataset_lookup_key(output)) {
          matched = true
        }
      }
    }
    if matched {
      result.push(job.id)
    }
  }
  result
}

///|
pub fn LineageGraph::impacted_jobs(
  self : LineageGraph,
  dataset : DatasetId,
) -> Array[JobId] {
  affected_jobs(self, dataset, true)
}

///|
pub fn LineageGraph::upstream_jobs(
  self : LineageGraph,
  dataset : DatasetId,
) -> Array[JobId] {
  affected_jobs(self, dataset, false)
}
