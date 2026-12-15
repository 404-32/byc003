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
  nullable : Bool?
  children : Array[SchemaField]
}

///|
pub fn SchemaField::new(
  name : String,
  data_type : String,
  nullable : Bool,
) -> SchemaField {
  { name, data_type, nullable: Some(nullable), children: [], }
}

///|
pub fn SchemaField::from_openlineage(
  name : String,
  data_type : String,
  nullable : Bool?,
) -> SchemaField {
  { name, data_type, nullable, children: [], }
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
/// A materialized job in the lineage graph.
#derive(Eq, @debug.Debug)
pub struct JobRecord {
  id : JobId
  inputs : Array[DatasetId]
  outputs : Array[DatasetId]
  run_ids : Array[String]
  mut last_ingested_state : RunState
}

///|
/// Lifecycle interpretation of RunEvent states.
#derive(Eq, @debug.Debug)
pub(all) enum JobLifecycleState {
  Active
  Succeeded
  Aborted
  Failed
  Unknown
}

///|
pub fn JobLifecycleState::label(self : JobLifecycleState) -> String {
  match self {
    Active => "active"
    Succeeded => "succeeded"
    Aborted => "aborted"
    Failed => "failed"
    Unknown => "unknown"
  }
}

///|
fn lifecycle_state(state : RunState) -> JobLifecycleState {
  match state {
    Start | Running => Active
    Complete => Succeeded
    Abort => Aborted
    Fail => Failed
    Other => Unknown
  }
}

///|
#derive(Eq, @debug.Debug)
pub struct RunRecord {
  run_id : String
  job : JobId
  mut latest_event_time : String
  mut latest_event_time_key : EventTimeKey
  mut latest_event_type : RunState
  mut lifecycle_state : JobLifecycleState
  mut latest_ingestion_order : Int32
}

///|
#derive(Eq, @debug.Debug)
pub struct RunStatus {
  run_id : String
  job : JobId
  latest_event_time : String
  latest_event_type : RunState
  lifecycle_state : JobLifecycleState
}

///|
#derive(Eq, @debug.Debug)
pub struct JobStatus {
  job : JobId
  current_run_id : String?
  latest_event_time : String?
  latest_event_type : RunState?
  lifecycle_state : JobLifecycleState
  active_runs : Int32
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
  runs : Array[RunRecord]
  mut next_event_order : Int32
  mut loaded_event_count : Int32
  source_events : Array[OpenLineageEvent]
}

///|
pub fn LineageGraph::new() -> LineageGraph {
  {
    events: [],
    jobs: [],
    datasets: [],
    runs: [],
    next_event_order: 0,
    loaded_event_count: 0,
    source_events: [],
  }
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
fn find_run(graph : LineageGraph, run_id : String, job : JobId) -> Int32 {
  let mut index = 0
  while index < graph.runs.length() {
    let run = graph.runs[index]
    if run.run_id == run_id && run.job == job {
      return index
    }
    index += 1
  }
  -1
}

///|
fn event_precedes_record(
  event : LineageEvent,
  ingestion_order : Int32,
  run : RunRecord,
) -> Bool {
  let event_time_key = parse_event_time(event.event_time)
  if event_time_key < run.latest_event_time_key {
    true
  } else if event_time_key > run.latest_event_time_key {
    false
  } else {
    ingestion_order <= run.latest_ingestion_order
  }
}

///|
fn update_run_state(
  graph : LineageGraph,
  event : LineageEvent,
  ingestion_order : Int32,
) -> Unit {
  let run_index = find_run(graph, event.run_id, event.job)
  if run_index >= 0 {
    let run = graph.runs[run_index]
    if event_precedes_record(event, ingestion_order, run) {
      return
    }
    run.latest_event_time = event.event_time
    run.latest_event_time_key = parse_event_time(event.event_time)
    run.latest_event_type = event.state
    run.latest_ingestion_order = ingestion_order
    let next_lifecycle = lifecycle_state(event.state)
    if next_lifecycle != Unknown {
      run.lifecycle_state = next_lifecycle
    }
  } else {
    graph.runs.push({
      run_id: event.run_id,
      job: event.job,
      latest_event_time: event.event_time,
      latest_event_time_key: parse_event_time(event.event_time),
      latest_event_type: event.state,
      lifecycle_state: lifecycle_state(event.state),
      latest_ingestion_order: ingestion_order,
    })
  }
}

///|
fn run_record_precedes_record(left : RunRecord, right : RunRecord) -> Bool {
  left.latest_event_time_key < right.latest_event_time_key ||
  (
    left.latest_event_time_key == right.latest_event_time_key &&
    left.latest_ingestion_order <= right.latest_ingestion_order
  )
}

///|
pub fn LineageGraph::apply(self : LineageGraph, event : LineageEvent) -> Bool {
  if self.events.contains(event) {
    return false
  }
  let ingestion_order = self.next_event_order
  self.next_event_order += 1
  self.events.push(event)
  self.source_events.push(Run(event))
  self.loaded_event_count += 1
  update_run_state(self, event, ingestion_order)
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
    record.last_ingested_state = event.state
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
      last_ingested_state: event.state,
    })
  }
  true
}

///|
pub fn LineageGraph::apply_job_event(
  self : LineageGraph,
  event : JobEvent,
) -> Unit {
  let source_event = Job(event)
  if self.source_events.contains(source_event) {
    return
  }
  self.source_events.push(source_event)
  self.loaded_event_count += 1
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
    self.jobs.push({
      id: event.job,
      inputs,
      outputs,
      run_ids: [],
      last_ingested_state: Other,
    })
  }
}

///|
pub fn LineageGraph::apply_dataset_event(
  self : LineageGraph,
  event : DatasetEvent,
) -> Unit {
  let source_event = Dataset(event)
  if self.source_events.contains(source_event) {
    return
  }
  self.source_events.push(source_event)
  self.loaded_event_count += 1
  add_unique_dataset(self.datasets, event.dataset.id)
}

///|
pub fn LineageGraph::apply_openlineage_event(
  self : LineageGraph,
  event : OpenLineageEvent,
) -> Unit {
  match event {
    Run(event) => ignore(self.apply(event))
    Job(event) => self.apply_job_event(event)
    Dataset(event) => self.apply_dataset_event(event)
  }
}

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
  let mut current : RunRecord? = None
  let mut active_runs = 0
  for run in self.runs {
    if run.job == job {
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
      if find_job(self, job) >= 0 {
        Some({
          job,
          current_run_id: None,
          latest_event_time: None,
          latest_event_type: None,
          lifecycle_state: Unknown,
          active_runs: 0,
        })
      } else {
        None
      }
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
  self.source_events.copy()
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
    if downstream {
      for input in job.inputs {
        if input == dataset || affected_datasets.contains(input) {
          matched = true
        }
      }
    } else {
      for output in job.outputs {
        if output == dataset || affected_datasets.contains(output) {
          matched = true
        }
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
  diff_schema_fields(before, after, "", changes)
  changes
}

///|
fn diff_schema_fields(
  before : Array[SchemaField],
  after : Array[SchemaField],
  prefix : String,
  changes : Array[SchemaChange],
) -> Unit {
  for old_field in before {
    let path = if prefix.is_empty() {
      old_field.name
    } else {
      "\{prefix}.\{old_field.name}"
    }
    let mut found = false
    for new_field in after {
      if old_field.name == new_field.name {
        found = true
        if old_field.data_type != new_field.data_type {
          changes.push(
            TypeChanged(path, old_field.data_type, new_field.data_type),
          )
        }
        match (old_field.nullable, new_field.nullable) {
          (Some(before), Some(after)) =>
            if before != after {
              changes.push(NullabilityChanged(path, before, after))
            }
          _ => ()
        }
        diff_schema_fields(
          old_field.children,
          new_field.children,
          path,
          changes,
        )
      }
    }
    if !found {
      changes.push(Removed(path, old_field.data_type))
    }
  }
  for new_field in after {
    let path = if prefix.is_empty() {
      new_field.name
    } else {
      "\{prefix}.\{new_field.name}"
    }
    let mut found = false
    for old_field in before {
      if old_field.name == new_field.name {
        found = true
      }
    }
    if !found {
      changes.push(Added(path, new_field.data_type))
    }
  }
}
