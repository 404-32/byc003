///|
/// OpenLineage compatibility baseline used by this package.
pub const OPENLINEAGE_SPEC_VERSION = "2.0.2"

///|
pub const RUN_EVENT_SCHEMA_URL = "https://openlineage.io/spec/2-0-2/OpenLineage.json#/$defs/RunEvent"

///|
pub const SCHEMA_DATASET_FACET_SCHEMA_URL = "https://openlineage.io/spec/facets/1-2-0/SchemaDatasetFacet.json#/$defs/SchemaDatasetFacet"

///|
/// OpenLineage run states supported by MoonLineage.
#derive(Eq, @debug.Debug)
pub(all) enum RunState {
  Start
  Running
  Complete
  Abort
  Fail
  Other
}

///|
pub fn RunState::event_type(self : RunState) -> String {
  match self {
    Start => "START"
    Running => "RUNNING"
    Complete => "COMPLETE"
    Abort => "ABORT"
    Fail => "FAIL"
    Other => "OTHER"
  }
}

///|
pub fn RunState::parse(value : StringView) -> RunState? {
  match value {
    "START" => Some(Start)
    "RUNNING" => Some(Running)
    "COMPLETE" => Some(Complete)
    "ABORT" => Some(Abort)
    "FAIL" => Some(Fail)
    "OTHER" => Some(Other)
    _ => None
  }
}

///|
/// Identifies a dataset namespace and name as defined by OpenLineage.
#derive(Eq, @debug.Debug)
pub struct DatasetId {
  namespace_id : String
  name : String
}

///|
pub fn DatasetId::new(namespace_id : String, name : String) -> DatasetId {
  { namespace_id, name, }
}

///|
pub fn DatasetId::qualified_name(self : DatasetId) -> String {
  "\{self.namespace_id}/\{self.name}"
}

///|
/// Identifies a producing job.
#derive(Eq, @debug.Debug)
pub struct JobId {
  namespace_id : String
  name : String
}

///|
pub fn JobId::new(namespace_id : String, name : String) -> JobId {
  { namespace_id, name, }
}

///|
pub fn JobId::qualified_name(self : JobId) -> String {
  "\{self.namespace_id}/\{self.name}"
}

///|
/// A field from an OpenLineage schema facet.
#derive(Eq, @debug.Debug)
pub struct SchemaField {
  name : String
  data_type : String
  nullable : Bool
}

///|
pub fn SchemaField::new(
  name : String,
  data_type : String,
  nullable : Bool,
) -> SchemaField {
  { name, data_type, nullable, }
}

///|
/// A bounded view of our schema facet representation.
#derive(Eq, @debug.Debug)
pub struct DatasetRef {
  id : DatasetId
  schema : Array[SchemaField]
  facets : Map[String, Json]
  input_facets : Map[String, Json]
  output_facets : Map[String, Json]
  extensions : Map[String, Json]
  mut has_facets : Bool
  mut has_input_facets : Bool
  mut has_output_facets : Bool
}

///|
pub fn DatasetRef::new(id : DatasetId) -> DatasetRef {
  {
    id,
    schema: [],
    facets: Map([]),
    input_facets: Map([]),
    output_facets: Map([]),
    extensions: Map([]),
    has_facets: false,
    has_input_facets: false,
    has_output_facets: false,
  }
}

///|
pub fn DatasetRef::with_schema(
  id : DatasetId,
  schema : Array[SchemaField],
) -> DatasetRef {
  {
    id,
    schema,
    facets: Map([]),
    input_facets: Map([]),
    output_facets: Map([]),
    extensions: Map([]),
    has_facets: false,
    has_input_facets: false,
    has_output_facets: false,
  }
}

///|
pub fn DatasetRef::with_facets(
  id : DatasetId,
  schema : Array[SchemaField],
  facets : Map[String, Json],
  input_facets : Map[String, Json],
  output_facets : Map[String, Json],
) -> DatasetRef {
  {
    id,
    schema,
    facets,
    input_facets,
    output_facets,
    extensions: Map([]),
    has_facets: !facets.is_empty(),
    has_input_facets: !input_facets.is_empty(),
    has_output_facets: !output_facets.is_empty(),
  }
}

///|
/// A normalized OpenLineage RunEvent.
#derive(Eq, @debug.Debug)
pub struct LineageEvent {
  event_time : String
  producer : String
  schema_url : String
  state : RunState
  run_id : String
  job : JobId
  inputs : Array[DatasetRef]
  outputs : Array[DatasetRef]
  run_facets : Map[String, Json]
  job_facets : Map[String, Json]
  extensions : Map[String, Json]
  run_extensions : Map[String, Json]
  job_extensions : Map[String, Json]
  mut has_run_facets : Bool
  mut has_job_facets : Bool
  mut has_inputs : Bool
  mut has_outputs : Bool
}

///|
pub fn LineageEvent::new(
  event_time : String,
  producer : String,
  state : RunState,
  run_id : String,
  job : JobId,
  inputs : Array[DatasetRef],
  outputs : Array[DatasetRef],
) -> LineageEvent {
  {
    event_time,
    producer,
    schema_url: RUN_EVENT_SCHEMA_URL,
    state,
    run_id,
    job,
    inputs,
    outputs,
    run_facets: Map([]),
    job_facets: Map([]),
    extensions: Map([]),
    run_extensions: Map([]),
    job_extensions: Map([]),
    has_run_facets: false,
    has_job_facets: false,
    has_inputs: true,
    has_outputs: true,
  }
}

///|
pub fn LineageEvent::with_facets(
  event_time : String,
  producer : String,
  schema_url : String,
  state : RunState,
  run_id : String,
  job : JobId,
  run_facets : Map[String, Json],
  job_facets : Map[String, Json],
  inputs : Array[DatasetRef],
  outputs : Array[DatasetRef],
) -> LineageEvent {
  {
    event_time,
    producer,
    schema_url,
    state,
    run_id,
    job,
    inputs,
    outputs,
    run_facets,
    job_facets,
    extensions: Map([]),
    run_extensions: Map([]),
    job_extensions: Map([]),
    has_run_facets: !run_facets.is_empty(),
    has_job_facets: !job_facets.is_empty(),
    has_inputs: true,
    has_outputs: true,
  }
}

///|
pub fn LineageEvent::signature(self : LineageEvent) -> String {
  "\{self.run_id}|\{self.state.event_type()}|\{self.job.qualified_name()}"
}

///|
/// A materialized job in the lineage graph.
#derive(Eq, @debug.Debug)
pub struct JobRecord {
  id : JobId
  inputs : Array[DatasetId]
  outputs : Array[DatasetId]
  run_ids : Array[String]
  mut last_state : RunState
}

///|
/// One schema-level change between two dataset snapshots.
#derive(Eq, @debug.Debug)
pub(all) enum SchemaChange {
  Added(String, String)
  Removed(String, String)
  TypeChanged(String, String, String)
  NullabilityChanged(String, Bool, Bool)
}

///|
pub fn SchemaChange::describe(self : SchemaChange) -> String {
  match self {
    Added(name, data_type) => "added field \{name} (\{data_type})"
    Removed(name, data_type) => "removed field \{name} (\{data_type})"
    TypeChanged(name, before, after) =>
      "changed type of \{name}: \{before} -> \{after}"
    NullabilityChanged(name, before, after) =>
      "changed nullability of \{name}: \{before} -> \{after}"
  }
}

///|
/// Incremental lineage graph. Events are idempotent by run/state/job signature.
#derive(Eq, @debug.Debug)
pub struct LineageGraph {
  events : Array[LineageEvent]
  jobs : Array[JobRecord]
  datasets : Array[DatasetId]
}

///|
pub fn LineageGraph::new() -> LineageGraph {
  { events: [], jobs: [], datasets: [], }
}

///|
fn add_unique_dataset(datasets : Array[DatasetId], id : DatasetId) -> Unit {
  if !datasets.contains(id) {
    datasets.push(id)
  }
}

///|
fn add_unique_dataset_id(ids : Array[DatasetId], id : DatasetId) -> Unit {
  if !ids.contains(id) {
    ids.push(id)
  }
}

///|
fn add_unique_string(values : Array[String], value : String) -> Unit {
  if !values.contains(value) {
    values.push(value)
  }
}

///|
fn find_job(graph : LineageGraph, id : JobId) -> Int32 {
  let mut index = 0
  while index < graph.jobs.length() {
    if graph.jobs[index].id == id {
      return index
    }
    index += 1
  }
  -1
}

///|
pub fn LineageGraph::apply(self : LineageGraph, event : LineageEvent) -> Bool {
  if self.events.contains(event) {
    return false
  }
  for existing in self.events {
    if existing.signature() == event.signature() {
      return false
    }
  }
  self.events.push(event)
  let job_index = find_job(self, event.job)
  if job_index >= 0 {
    let record = self.jobs[job_index]
    for input in event.inputs {
      add_unique_dataset_id(record.inputs, input.id)
      add_unique_dataset(self.datasets, input.id)
    }
    for output in event.outputs {
      add_unique_dataset_id(record.outputs, output.id)
      add_unique_dataset(self.datasets, output.id)
    }
    add_unique_string(record.run_ids, event.run_id)
    record.last_state = event.state
  } else {
    let inputs = []
    for input in event.inputs {
      add_unique_dataset_id(inputs, input.id)
      add_unique_dataset(self.datasets, input.id)
    }
    let outputs = []
    for output in event.outputs {
      add_unique_dataset_id(outputs, output.id)
      add_unique_dataset(self.datasets, output.id)
    }
    let run_ids = [event.run_id]
    self.jobs.push({
      id: event.job,
      inputs,
      outputs,
      run_ids,
      last_state: event.state,
    })
  }
  true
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
pub fn LineageGraph::job_count(self : LineageGraph) -> Int32 {
  self.jobs.length()
}

///|
pub fn LineageGraph::dataset_count(self : LineageGraph) -> Int32 {
  self.datasets.length()
}

///|
fn direct_datasets(
  graph : LineageGraph,
  dataset : DatasetId,
  downstream : Bool,
) -> Array[DatasetId] {
  let result = []
  for job in graph.jobs {
    let matches = if downstream {
      job.inputs.contains(dataset)
    } else {
      job.outputs.contains(dataset)
    }
    if matches {
      let candidates = if downstream { job.outputs } else { job.inputs }
      for candidate in candidates {
        add_unique_dataset_id(result, candidate)
      }
    }
  }
  result
}

///|
fn transitive_datasets(
  graph : LineageGraph,
  dataset : DatasetId,
  downstream : Bool,
) -> Array[DatasetId] {
  let visited = [dataset]
  let result = []
  let mut frontier = [dataset]
  while !frontier.is_empty() {
    let next = []
    for current in frontier {
      for candidate in direct_datasets(graph, current, downstream) {
        if !visited.contains(candidate) {
          visited.push(candidate)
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
  let result = []
  for job in graph.jobs {
    let mut matched = false
    for input in job.inputs {
      if affected_datasets.contains(input) {
        matched = true
      }
    }
    for output in job.outputs {
      if affected_datasets.contains(output) {
        matched = true
      }
    }
    if matched && !result.contains(job.id) {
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

///|
/// Computes a deterministic schema diff, including field additions, removals,
/// type changes, and nullability changes.
pub fn diff_schema(
  before : Array[SchemaField],
  after : Array[SchemaField],
) -> Array[SchemaChange] {
  let changes = []
  for old_field in before {
    let mut found = false
    for new_field in after {
      if old_field.name == new_field.name {
        found = true
        if old_field.data_type != new_field.data_type {
          changes.push(
            TypeChanged(
              old_field.name,
              old_field.data_type,
              new_field.data_type,
            ),
          )
        }
        if old_field.nullable != new_field.nullable {
          changes.push(
            NullabilityChanged(
              old_field.name,
              old_field.nullable,
              new_field.nullable,
            ),
          )
        }
      }
    }
    if !found {
      changes.push(Removed(old_field.name, old_field.data_type))
    }
  }
  for new_field in after {
    let mut found = false
    for old_field in before {
      if old_field.name == new_field.name {
        found = true
      }
    }
    if !found {
      changes.push(Added(new_field.name, new_field.data_type))
    }
  }
  changes
}
