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
pub fn DatasetId::namespace_id(self : DatasetId) -> String {
  self.namespace_id
}

///|
pub fn DatasetId::name(self : DatasetId) -> String {
  self.name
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
pub fn JobId::namespace_id(self : JobId) -> String {
  self.namespace_id
}

///|
pub fn JobId::name(self : JobId) -> String {
  self.name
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
fn DatasetRef::from_owned_facets(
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
pub fn DatasetRef::with_schema(
  id : DatasetId,
  schema : Array[SchemaField],
) -> DatasetRef {
  DatasetRef::from_owned_facets(
    id,
    clone_schema_fields(schema),
    Map([]),
    Map([]),
    Map([]),
  )
}

///|
pub fn DatasetRef::with_facets(
  id : DatasetId,
  schema : Array[SchemaField],
  facets : Map[String, Json],
  input_facets : Map[String, Json],
  output_facets : Map[String, Json],
) -> DatasetRef {
  DatasetRef::from_owned_facets(
    id,
    clone_schema_fields(schema),
    clone_map(facets),
    clone_map(input_facets),
    clone_map(output_facets),
  )
}

///|
priv enum SchemaFieldCloneTask {
  CloneSchemaField(SchemaField, Array[SchemaField])
}

///|
fn clone_schema_fields(fields : Array[SchemaField]) -> Array[SchemaField] {
  let result : Array[SchemaField] = []
  let tasks : Array[SchemaFieldCloneTask] = []
  let mut index = fields.length() - 1
  while index >= 0 {
    tasks.push(CloneSchemaField(fields[index], result))
    index -= 1
  }
  while !tasks.is_empty() {
    match tasks.unsafe_pop() {
      CloneSchemaField(field, target) => {
        let children : Array[SchemaField] = []
        target.push({
          name: field.name,
          data_type: field.data_type,
          nullable: field.nullable,
          children,
        })
        let mut child_index = field.children.length() - 1
        while child_index >= 0 {
          tasks.push(CloneSchemaField(field.children[child_index], children))
          child_index -= 1
        }
      }
    }
  }
  result
}

///|
fn clone_dataset_ref(value : DatasetRef) -> DatasetRef {
  {
    id: value.id,
    schema: clone_schema_fields(value.schema),
    facets: clone_map(value.facets),
    input_facets: clone_map(value.input_facets),
    output_facets: clone_map(value.output_facets),
    extensions: clone_map(value.extensions),
    has_facets: value.has_facets,
    has_input_facets: value.has_input_facets,
    has_output_facets: value.has_output_facets,
  }
}

///|
fn LineageEvent::from_owned_facets(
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
  let owned_inputs = []
  for input in inputs {
    owned_inputs.push(clone_dataset_ref(input))
  }
  let owned_outputs = []
  for output in outputs {
    owned_outputs.push(clone_dataset_ref(output))
  }
  {
    event_time,
    producer,
    schema_url,
    state,
    run_id,
    job,
    inputs: owned_inputs,
    outputs: owned_outputs,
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
fn clone_lineage_event(value : LineageEvent) -> LineageEvent {
  let inputs = []
  for input in value.inputs {
    inputs.push(clone_dataset_ref(input))
  }
  let outputs = []
  for output in value.outputs {
    outputs.push(clone_dataset_ref(output))
  }
  {
    event_time: value.event_time,
    producer: value.producer,
    schema_url: value.schema_url,
    state: value.state,
    run_id: value.run_id,
    job: value.job,
    inputs,
    outputs,
    run_facets: clone_map(value.run_facets),
    job_facets: clone_map(value.job_facets),
    extensions: clone_map(value.extensions),
    run_extensions: clone_map(value.run_extensions),
    job_extensions: clone_map(value.job_extensions),
    has_run_facets: value.has_run_facets,
    has_job_facets: value.has_job_facets,
    has_inputs: value.has_inputs,
    has_outputs: value.has_outputs,
  }
}

///|
fn clone_dataset_event(value : DatasetEvent) -> DatasetEvent {
  {
    event_time: value.event_time,
    producer: value.producer,
    schema_url: value.schema_url,
    dataset: clone_dataset_ref(value.dataset),
    extensions: clone_map(value.extensions),
  }
}

///|
fn clone_job_event(value : JobEvent) -> JobEvent {
  let inputs = []
  for input in value.inputs {
    inputs.push(clone_dataset_ref(input))
  }
  let outputs = []
  for output in value.outputs {
    outputs.push(clone_dataset_ref(output))
  }
  {
    event_time: value.event_time,
    producer: value.producer,
    schema_url: value.schema_url,
    job: value.job,
    job_facets: clone_map(value.job_facets),
    inputs,
    outputs,
    extensions: clone_map(value.extensions),
    job_extensions: clone_map(value.job_extensions),
    has_job_facets: value.has_job_facets,
    has_inputs: value.has_inputs,
    has_outputs: value.has_outputs,
  }
}

///|
fn clone_openlineage_event(value : OpenLineageEvent) -> OpenLineageEvent {
  match value {
    Run(event) => Run(clone_lineage_event(event))
    Dataset(event) => Dataset(clone_dataset_event(event))
    Job(event) => Job(clone_job_event(event))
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
  LineageEvent::from_owned_facets(
    event_time,
    producer,
    RUN_EVENT_SCHEMA_URL,
    state,
    run_id,
    job,
    Map([]),
    Map([]),
    inputs,
    outputs,
  )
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
  LineageEvent::from_owned_facets(
    event_time,
    producer,
    schema_url,
    state,
    run_id,
    job,
    clone_map(run_facets),
    clone_map(job_facets),
    inputs.copy(),
    outputs.copy(),
  )
}

///|
/// A materialized job in the lineage graph.
#derive(Eq, @debug.Debug)
pub struct JobRecord {
  id : JobId
  inputs : Array[DatasetId]
  outputs : Array[DatasetId]
  priv input_indices : Map[String, Bool]
  priv output_indices : Map[String, Bool]
  run_ids : Array[String]
  priv run_indices : Map[String, Bool]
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
  mut lifecycle_event_time_key : EventTimeKey
  mut lifecycle_ingestion_order : Int32
  mut has_lifecycle_event : Bool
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
