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

///|
/// Incremental lineage graph. Events are idempotent by run/state/job signature.
#derive(Eq, @debug.Debug)
pub struct LineageGraph {
  priv events : Array[LineageEvent]
  priv jobs : Array[JobRecord]
  priv job_indices : Map[String, Int32]
  priv datasets : Array[DatasetId]
  priv dataset_indices : Map[String, Int32]
  priv input_jobs : Map[String, Array[Int32]]
  priv output_jobs : Map[String, Array[Int32]]
  priv runs : Array[RunRecord]
  priv run_indices : Map[String, Int32]
  priv mut next_event_order : Int32
  priv mut loaded_event_count : Int32
  priv source_events : Array[OpenLineageEvent]
  priv source_event_indices : Map[String, Array[Int32]]
}

///|
fn json_map_within_encoded_depth(
  values : Map[String, Json],
  prefix_depth : Int32,
) -> Bool {
  let limit = MAX_JSON_NESTING_DEPTH - prefix_depth
  if limit <= 0 {
    return false
  }
  validate_json_value_nesting_limit(Json::object(values), limit) is Ok(_)
}

///|
fn schema_fields_within_encoded_depth(
  fields : Array[SchemaField],
  start_depth : Int32,
) -> Bool {
  let pending_fields : Array[Array[SchemaField]] = [fields]
  let pending_depths : Array[Int32] = [start_depth]
  while !pending_fields.is_empty() {
    let current = pending_fields.unsafe_pop()
    let depth = pending_depths.unsafe_pop()
    if depth > MAX_JSON_NESTING_DEPTH {
      return false
    }
    let child_depth = depth + 2
    for field in current {
      if !field.children.is_empty() {
        if child_depth > MAX_JSON_NESTING_DEPTH {
          return false
        }
        pending_fields.push(field.children)
        pending_depths.push(child_depth)
      }
    }
  }
  true
}

///|
fn dataset_ref_within_encoded_depth(
  dataset : DatasetRef,
  dataset_depth : Int32,
) -> Bool {
  json_map_within_encoded_depth(dataset.extensions, dataset_depth - 1) &&
  json_map_within_encoded_depth(dataset.facets, dataset_depth) &&
  json_map_within_encoded_depth(dataset.input_facets, dataset_depth) &&
  json_map_within_encoded_depth(dataset.output_facets, dataset_depth) &&
  schema_fields_within_encoded_depth(dataset.schema, dataset_depth + 4)
}

///|
fn lineage_event_within_encoded_depth(event : LineageEvent) -> Bool {
  if !json_map_within_encoded_depth(event.extensions, 0) ||
    !json_map_within_encoded_depth(event.run_extensions, 1) ||
    !json_map_within_encoded_depth(event.run_facets, 2) ||
    !json_map_within_encoded_depth(event.job_extensions, 1) ||
    !json_map_within_encoded_depth(event.job_facets, 2) {
    return false
  }
  for dataset in event.inputs {
    if !dataset_ref_within_encoded_depth(dataset, 3) {
      return false
    }
  }
  for dataset in event.outputs {
    if !dataset_ref_within_encoded_depth(dataset, 3) {
      return false
    }
  }
  true
}

///|
fn job_event_within_encoded_depth(event : JobEvent) -> Bool {
  if !json_map_within_encoded_depth(event.extensions, 0) ||
    !json_map_within_encoded_depth(event.job_extensions, 1) ||
    !json_map_within_encoded_depth(event.job_facets, 2) {
    return false
  }
  for dataset in event.inputs {
    if !dataset_ref_within_encoded_depth(dataset, 3) {
      return false
    }
  }
  for dataset in event.outputs {
    if !dataset_ref_within_encoded_depth(dataset, 3) {
      return false
    }
  }
  true
}

///|
fn dataset_event_within_encoded_depth(event : DatasetEvent) -> Bool {
  json_map_within_encoded_depth(event.extensions, 0) &&
  dataset_ref_within_encoded_depth(event.dataset, 2)
}

///|
pub fn LineageGraph::new() -> LineageGraph {
  {
    events: [],
    jobs: [],
    job_indices: Map([]),
    datasets: [],
    dataset_indices: Map([]),
    input_jobs: Map([]),
    output_jobs: Map([]),
    runs: [],
    run_indices: Map([]),
    next_event_order: 0,
    loaded_event_count: 0,
    source_events: [],
    source_event_indices: Map([]),
  }
}

///|
fn dataset_lookup_key(id : DatasetId) -> String {
  let namespace_id = id.namespace_id()
  "\{namespace_id.length()}:\{namespace_id}:\{id.name()}"
}

///|
fn add_unique_dataset(graph : LineageGraph, id : DatasetId) -> Unit {
  let key = dataset_lookup_key(id)
  if graph.dataset_indices.get(key) is None {
    let index = graph.datasets.length()
    graph.datasets.push(id)
    graph.dataset_indices.set(key, index)
  }
}

///|
const DEDUP_HASH_OFFSET : UInt64 = 14695981039346656037UL

///|
const DEDUP_HASH_PRIME : UInt64 = 1099511628211UL

///|
fn dedup_hash_mix(state : UInt64, value : UInt64) -> UInt64 {
  (state ^ value) * DEDUP_HASH_PRIME
}

///|
fn dedup_hash_string(state : UInt64, value : StringView) -> UInt64 {
  let mut hash = dedup_hash_mix(state, value.length().to_uint64())
  for unit in value.code_units() {
    hash = dedup_hash_mix(hash, unit.to_uint64())
  }
  hash
}

///|
fn decimal_strip_leading_zeros(value : String) -> String {
  let units = value.code_units()
  let mut first = 0
  while first < units.length() && units[first].to_int() == 48 {
    first += 1
  }
  if first == units.length() {
    return "0"
  }
  let result = StringBuilder()
  while first < units.length() {
    result.write_char(units[first].unsafe_to_char())
    first += 1
  }
  result.to_string()
}

///|
fn decimal_compare_magnitude(left : String, right : String) -> Int32 {
  let left_units = left.code_units()
  let right_units = right.code_units()
  if left_units.length() != right_units.length() {
    return if left_units.length() < right_units.length() { -1 } else { 1 }
  }
  let mut index = 0
  while index < left_units.length() {
    let left_code = left_units[index].to_int()
    let right_code = right_units[index].to_int()
    if left_code < right_code {
      return -1
    } else if left_code > right_code {
      return 1
    }
    index += 1
  }
  0
}

///|
fn decimal_add_magnitude(left : String, right : String) -> String {
  let left_units = left.code_units()
  let right_units = right.code_units()
  let mut left_index = left_units.length() - 1
  let mut right_index = right_units.length() - 1
  let mut carry = 0
  let reversed = []
  while left_index >= 0 || right_index >= 0 || carry > 0 {
    let left_digit = if left_index >= 0 {
      left_units[left_index].to_int() - 48
    } else {
      0
    }
    let right_digit = if right_index >= 0 {
      right_units[right_index].to_int() - 48
    } else {
      0
    }
    let total = left_digit + right_digit + carry
    reversed.push(total % 10)
    carry = total / 10
    left_index -= 1
    right_index -= 1
  }
  let result = StringBuilder()
  let mut index = reversed.length() - 1
  while index >= 0 {
    result.write_char((48 + reversed[index]).unsafe_to_char())
    index -= 1
  }
  result.to_string()
}

///|
fn decimal_sub_magnitude(left : String, right : String) -> String {
  let left_units = left.code_units()
  let right_units = right.code_units()
  let mut left_index = left_units.length() - 1
  let mut right_index = right_units.length() - 1
  let mut borrow = 0
  let reversed = []
  while left_index >= 0 {
    let mut digit = left_units[left_index].to_int() - 48 - borrow
    if right_index >= 0 {
      digit -= right_units[right_index].to_int() - 48
      right_index -= 1
    }
    if digit < 0 {
      digit += 10
      borrow = 1
    } else {
      borrow = 0
    }
    reversed.push(digit)
    left_index -= 1
  }
  let mut last = reversed.length() - 1
  while last > 0 && reversed[last] == 0 {
    last -= 1
  }
  let result = StringBuilder()
  while last >= 0 {
    result.write_char((48 + reversed[last]).unsafe_to_char())
    last -= 1
  }
  result.to_string()
}

///|
fn decimal_adjust_exponent(
  negative : Bool,
  magnitude : String,
  delta : Int32,
) -> String {
  if delta == 0 {
    if negative && magnitude != "0" {
      "-" + magnitude
    } else {
      magnitude
    }
  } else {
    let small_negative = delta < 0
    let small_magnitude = (if small_negative { -delta } else { delta }).to_string()
    if magnitude == "0" {
      return if small_negative {
        "-" + small_magnitude
      } else {
        small_magnitude
      }
    }
    if negative == small_negative {
      let sum = decimal_add_magnitude(magnitude, small_magnitude)
      if negative {
        "-" + sum
      } else {
        sum
      }
    } else {
      let comparison = decimal_compare_magnitude(magnitude, small_magnitude)
      if comparison == 0 {
        "0"
      } else if comparison > 0 {
        let difference = decimal_sub_magnitude(magnitude, small_magnitude)
        if negative {
          "-" + difference
        } else {
          difference
        }
      } else {
        let difference = decimal_sub_magnitude(small_magnitude, magnitude)
        if small_negative {
          "-" + difference
        } else {
          difference
        }
      }
    }
  }
}

///|
fn canonical_json_number_text(raw : String) -> String {
  let units = raw.code_units()
  if units.length() == 0 {
    return raw
  }
  let mut index = 0
  let negative = units[0].to_int() == 45
  if negative {
    index = 1
  }
  if index >= units.length() {
    return raw
  }
  let digits = StringBuilder()
  let mut saw_dot = false
  let mut saw_digit = false
  let mut fraction_digits = 0
  while index < units.length() {
    let code = units[index].to_int()
    if code >= 48 && code <= 57 {
      saw_digit = true
      digits.write_char(code.unsafe_to_char())
      if saw_dot {
        fraction_digits += 1
      }
      index += 1
    } else if code == 46 && !saw_dot {
      saw_dot = true
      index += 1
    } else if code == 101 || code == 69 {
      break
    } else {
      return raw
    }
  }
  if !saw_digit {
    return raw
  }
  let digit_units = digits.to_string().code_units()
  let mut first = 0
  while first < digit_units.length() && digit_units[first].to_int() == 48 {
    first += 1
  }
  if first == digit_units.length() {
    return "0"
  }
  let mut last = digit_units.length() - 1
  while last > first && digit_units[last].to_int() == 48 {
    last -= 1
  }
  let significant = StringBuilder()
  let mut digit_index = first
  while digit_index <= last {
    significant.write_char(digit_units[digit_index].unsafe_to_char())
    digit_index += 1
  }
  let trailing_zeros = digit_units.length() - last - 1
  let delta = trailing_zeros - fraction_digits
  let mut exponent_negative = false
  let mut exponent_magnitude = "0"
  if index < units.length() {
    index += 1
    if index >= units.length() {
      return raw
    }
    let exp_code = units[index].to_int()
    if exp_code == 45 || exp_code == 43 {
      exponent_negative = exp_code == 45
      index += 1
    }
    let exp_digits = StringBuilder()
    while index < units.length() {
      let code = units[index].to_int()
      if code < 48 || code > 57 {
        return raw
      }
      exp_digits.write_char(code.unsafe_to_char())
      index += 1
    }
    if exp_digits.to_string().is_empty() {
      return raw
    }
    exponent_magnitude = decimal_strip_leading_zeros(exp_digits.to_string())
  }
  let adjusted = decimal_adjust_exponent(
    exponent_negative, exponent_magnitude, delta,
  )
  let result = StringBuilder()
  if negative {
    result.write_char('-')
  }
  result.write(significant.to_string())
  result.write_char('e')
  result.write(adjusted)
  result.to_string()
}

///|
fn json_number_hash_key(value : Json) -> String {
  match value {
    Number(number, repr~) =>
      match repr {
        Some(raw) => canonical_json_number_text(raw)
        None => canonical_json_number_text(number.to_string())
      }
    _ => ""
  }
}

///|
fn json_number_is_exact_integer(value : Json) -> Bool {
  // Canonical nonzero decimals are "<significant digits>e<exponent>".
  // They are integers exactly when the adjusted exponent is non-negative.
  let canonical = json_number_hash_key(value)
  if canonical == "0" {
    return true
  }
  let units = canonical.code_units()
  let mut index = 0
  while index < units.length() && units[index].to_int() != 101 {
    index += 1
  }
  if index + 1 >= units.length() {
    return false
  }
  units[index + 1].to_int() != 45
}

///|
fn json_number_exact_equal(left : Json, right : Json) -> Bool {
  match (left, right) {
    (Number(a, repr=a_repr), Number(b, repr=b_repr)) =>
      match (a_repr, b_repr) {
        // Parsed numeric literals carry exact decimal text. Do not trust a
        // Double that overflowed or underflowed while parsing that text.
        (Some(_), _) | (_, Some(_)) =>
          json_number_hash_key(left) == json_number_hash_key(right)
        (None, None) =>
          if !a.is_finite() || !b.is_finite() {
            a == b
          } else {
            json_number_hash_key(left) == json_number_hash_key(right)
          }
      }
    _ => false
  }
}

///|
fn json_exact_equal(left : Json, right : Json) -> Bool {
  match (left, right) {
    (Null, Null) | (True, True) | (False, False) => true
    (Number(_, ..), Number(_, ..)) => json_number_exact_equal(left, right)
    (String(a), String(b)) => a == b
    (Array(a), Array(b)) => {
      if a.length() != b.length() {
        return false
      }
      let mut index = 0
      while index < a.length() {
        if !json_exact_equal(a[index], b[index]) {
          return false
        }
        index += 1
      }
      true
    }
    (Object(a), Object(b)) => {
      if a.length() != b.length() {
        return false
      }
      let mut equal = true
      for key, value in a {
        if equal {
          match b.get(key) {
            Some(other) => if !json_exact_equal(value, other) { equal = false }
            None => equal = false
          }
        }
      }
      equal
    }
    _ => false
  }
}

///|
fn openlineage_event_exact_equal(
  left : OpenLineageEvent,
  right : OpenLineageEvent,
) -> Bool {
  json_exact_equal(
    encode_openlineage_event(left),
    encode_openlineage_event(right),
  )
}

///|
fn dedup_hash_json(state : UInt64, value : Json) -> UInt64 {
  match value {
    Null => dedup_hash_mix(state, 0UL)
    True => dedup_hash_mix(state, 1UL)
    False => dedup_hash_mix(state, 2UL)
    Number(_, ..) =>
      dedup_hash_string(dedup_hash_mix(state, 3UL), json_number_hash_key(value))
    String(text) => dedup_hash_string(dedup_hash_mix(state, 4UL), text)
    Array(values) => {
      let mut hash = dedup_hash_mix(state, 5UL)
      hash = dedup_hash_mix(hash, values.length().to_uint64())
      for item in values {
        hash = dedup_hash_json(hash, item)
      }
      hash
    }
    Object(values) => {
      let mut xor_value = 0UL
      let mut sum_value = 0UL
      let mut count = 0
      for key, item in values {
        let entry = dedup_hash_json(
          dedup_hash_string(DEDUP_HASH_OFFSET, key),
          item,
        )
        xor_value = xor_value ^ entry
        sum_value += entry
        count += 1
      }
      let mut hash = dedup_hash_mix(state, 6UL)
      hash = dedup_hash_mix(hash, count.to_uint64())
      hash = dedup_hash_mix(hash, xor_value)
      dedup_hash_mix(hash, sum_value)
    }
  }
}

///|
fn event_fingerprint(event : OpenLineageEvent) -> String {
  dedup_hash_json(DEDUP_HASH_OFFSET, encode_openlineage_event(event)).to_string(
    radix=16,
  )
}

///|
fn source_event_bucket_key(event : OpenLineageEvent) -> String {
  let base = match event {
    Run(value) => {
      let event_time = value.event_time
      let state = value.state.event_type()
      let run_id = value.run_id
      "R\{event_time.length()}:\{event_time}:\{state.length()}:\{state}:\{run_id.length()}:\{run_id}:\{job_lookup_key(value.job)}"
    }
    Dataset(value) => {
      let event_time = value.event_time
      "D\{event_time.length()}:\{event_time}:\{dataset_lookup_key(value.dataset.id)}"
    }
    Job(value) => {
      let event_time = value.event_time
      "J\{event_time.length()}:\{event_time}:\{job_lookup_key(value.job)}"
    }
  }
  "\{base}:\{event_fingerprint(event)}"
}

///|
fn contains_source_event(
  graph : LineageGraph,
  event : OpenLineageEvent,
  key : String,
) -> Bool {
  match graph.source_event_indices.get(key) {
    Some(indices) => {
      for index in indices {
        if openlineage_event_exact_equal(graph.source_events[index], event) {
          return true
        }
      }
      false
    }
    None => false
  }
}

///|
fn record_source_event(
  graph : LineageGraph,
  event : OpenLineageEvent,
  key : String,
) -> Unit {
  let index = graph.source_events.length()
  graph.source_events.push(event)
  match graph.source_event_indices.get(key) {
    Some(indices) => indices.push(index)
    None => graph.source_event_indices.set(key, [index])
  }
}

///|
fn register_job_edge(
  adjacency : Map[String, Array[Int32]],
  dataset : DatasetId,
  job_index : Int32,
) -> Unit {
  let key = dataset_lookup_key(dataset)
  let indices = match adjacency.get(key) {
    Some(value) => value
    None => {
      let value = []
      adjacency.set(key, value)
      value
    }
  }
  let length = indices.length()
  if length == 0 || indices[length - 1] < job_index {
    indices.push(job_index)
    return
  }
  let mut low = 0
  let mut high = length
  while low < high {
    let middle = low + (high - low) / 2
    if indices[middle] < job_index {
      low = middle + 1
    } else {
      high = middle
    }
  }
  if low < length && indices[low] == job_index {
    return
  }
  indices.insert(low, job_index)
}

///|
fn add_unique_dataset_id(
  ids : Array[DatasetId],
  indices : Map[String, Bool],
  id : DatasetId,
) -> Unit {
  let key = dataset_lookup_key(id)
  if indices.get(key) is None {
    indices.set(key, true)
    ids.push(id)
  }
}

///|
fn add_unique_run_id(record : JobRecord, run_id : String) -> Unit {
  if record.run_indices.get(run_id) is None {
    record.run_indices.set(run_id, true)
    record.run_ids.push(run_id)
  }
}

///|
fn job_lookup_key(id : JobId) -> String {
  let namespace_id = id.namespace_id()
  "\{namespace_id.length()}:\{namespace_id}:\{id.name()}"
}

///|
fn run_lookup_key(run_id : String, job : JobId) -> String {
  "\{run_id.length()}:\{run_id}:\{job_lookup_key(job)}"
}

///|
fn find_job(graph : LineageGraph, id : JobId) -> Int32 {
  match graph.job_indices.get(job_lookup_key(id)) {
    Some(index) => index
    None => -1
  }
}

///|
fn find_run(graph : LineageGraph, run_id : String, job : JobId) -> Int32 {
  match graph.run_indices.get(run_lookup_key(run_id, job)) {
    Some(index) => index
    None => -1
  }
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
fn event_precedes_lifecycle_record(
  event : LineageEvent,
  ingestion_order : Int32,
  run : RunRecord,
) -> Bool {
  if !run.has_lifecycle_event {
    return false
  }
  let event_time_key = parse_event_time(event.event_time)
  if event_time_key < run.lifecycle_event_time_key {
    true
  } else if event_time_key > run.lifecycle_event_time_key {
    false
  } else {
    ingestion_order <= run.lifecycle_ingestion_order
  }
}

///|
fn update_run_state(
  graph : LineageGraph,
  event : LineageEvent,
  ingestion_order : Int32,
) -> Unit {
  let run_index = find_run(graph, event.run_id, event.job)
  let event_time_key = parse_event_time(event.event_time)
  if run_index >= 0 {
    let run = graph.runs[run_index]
    if !event_precedes_record(event, ingestion_order, run) {
      run.latest_event_time = event.event_time
      run.latest_event_time_key = event_time_key
      run.latest_event_type = event.state
      run.latest_ingestion_order = ingestion_order
    }
    if event.state != Other &&
      !event_precedes_lifecycle_record(event, ingestion_order, run) {
      run.lifecycle_state = lifecycle_state(event.state)
      run.lifecycle_event_time_key = event_time_key
      run.lifecycle_ingestion_order = ingestion_order
      run.has_lifecycle_event = true
    }
  } else {
    let new_run_index = graph.runs.length()
    graph.runs.push({
      run_id: event.run_id,
      job: event.job,
      latest_event_time: event.event_time,
      latest_event_time_key: event_time_key,
      latest_event_type: event.state,
      lifecycle_state: lifecycle_state(event.state),
      latest_ingestion_order: ingestion_order,
      lifecycle_event_time_key: event_time_key,
      lifecycle_ingestion_order: ingestion_order,
      has_lifecycle_event: event.state != Other,
    })
    graph.run_indices.set(
      run_lookup_key(event.run_id, event.job),
      new_run_index,
    )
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
  if parse_event_time(event.event_time) is Invalid ||
    !lineage_event_within_encoded_depth(event) {
    return false
  }
  let event = match decode_run_event(encode_run_event(event)) {
    Ok(value) => value
    Err(_) => return false
  }
  let lookup_source = Run(event)
  let source_key = source_event_bucket_key(lookup_source)
  if contains_source_event(self, lookup_source, source_key) {
    return false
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
    run_indices.set(event.run_id, true)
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
  true
}

///|
pub fn LineageGraph::apply_job_event(
  self : LineageGraph,
  event : JobEvent,
) -> Unit {
  if parse_event_time(event.event_time) is Invalid ||
    !job_event_within_encoded_depth(event) {
    return
  }
  let event = match decode_job_event(encode_job_event(event)) {
    Ok(value) => value
    Err(_) => return
  }
  let lookup_source = Job(event)
  let source_key = source_event_bucket_key(lookup_source)
  if contains_source_event(self, lookup_source, source_key) {
    return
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
}

///|
pub fn LineageGraph::apply_dataset_event(
  self : LineageGraph,
  event : DatasetEvent,
) -> Unit {
  if parse_event_time(event.event_time) is Invalid ||
    !dataset_event_within_encoded_depth(event) {
    return
  }
  let event = match decode_dataset_event(encode_dataset_event(event)) {
    Ok(value) => value
    Err(_) => return
  }
  let lookup_source = Dataset(event)
  let source_key = source_event_bucket_key(lookup_source)
  if contains_source_event(self, lookup_source, source_key) {
    return
  }
  let source_event = Dataset(event)
  record_source_event(self, source_event, source_key)
  self.loaded_event_count += 1
  add_unique_dataset(self, event.dataset.id)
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
fn escape_schema_path_component(name : String) -> String {
  let output = StringBuilder()
  for char in name {
    if char == '\\' || char == '.' {
      output.write_char('\\')
    }
    output.write_char(char)
  }
  output.to_string()
}

///|
fn schema_path(prefix : String, name : String) -> String {
  let component = escape_schema_path_component(name)
  if prefix.is_empty() {
    component
  } else {
    "\{prefix}.\{component}"
  }
}

///|
priv enum SchemaDiffTask {
  DiffOldField(SchemaField, Map[String, SchemaField], String)
  DiffAddedFields(Array[SchemaField], Map[String, Bool], String)
}

///|
fn schema_fields_by_name(
  fields : Array[SchemaField],
) -> Map[String, SchemaField] {
  let by_name : Map[String, SchemaField] = Map([])
  for field in fields {
    by_name.set(field.name, field)
  }
  by_name
}

///|
fn schema_field_names(fields : Array[SchemaField]) -> Map[String, Bool] {
  let before_names : Map[String, Bool] = Map([])
  for field in fields {
    before_names.set(field.name, true)
  }
  before_names
}

///|
fn diff_schema_fields(
  before : Array[SchemaField],
  after : Array[SchemaField],
  prefix : String,
  changes : Array[SchemaChange],
) -> Unit {
  let tasks : Array[SchemaDiffTask] = []
  let after_by_name = schema_fields_by_name(after)
  tasks.push(DiffAddedFields(after, schema_field_names(before), prefix))
  let mut index = before.length() - 1
  while index >= 0 {
    tasks.push(DiffOldField(before[index], after_by_name, prefix))
    index -= 1
  }
  while !tasks.is_empty() {
    match tasks.unsafe_pop() {
      DiffAddedFields(new_fields, existing_names, parent_prefix) =>
        for new_field in new_fields {
          if existing_names.get(new_field.name) is None {
            changes.push(
              Added(
                schema_path(parent_prefix, new_field.name),
                new_field.data_type,
              ),
            )
          }
        }
      DiffOldField(old_field, after_by_name, parent_prefix) => {
        let path = schema_path(parent_prefix, old_field.name)
        match after_by_name.get(old_field.name) {
          Some(new_field) => {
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
            tasks.push(
              DiffAddedFields(
                new_field.children,
                schema_field_names(old_field.children),
                path,
              ),
            )
            let child_after = schema_fields_by_name(new_field.children)
            let mut child_index = old_field.children.length() - 1
            while child_index >= 0 {
              tasks.push(
                DiffOldField(old_field.children[child_index], child_after, path),
              )
              child_index -= 1
            }
          }
          None => changes.push(Removed(path, old_field.data_type))
        }
      }
    }
  }
}
