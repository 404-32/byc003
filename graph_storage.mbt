///|
/// Incremental lineage graph. Events are idempotent by run/state/job signature.
#derive(Eq, @debug.Debug)
struct LineageGraph {
  events : Array[LineageEvent]
  jobs : Array[JobRecord]
  job_indices : Map[String, Int32]
  datasets : Array[DatasetId]
  dataset_indices : Map[String, Int32]
  input_jobs : Map[String, Array[Int32]]
  output_jobs : Map[String, Array[Int32]]
  runs : Array[RunRecord]
  // Keyed by canonical Run UUID only. A Run UUID is globally unique and cannot
  // belong to two different jobs within one graph.
  run_indices : Map[String, Int32]
  mut next_event_order : Int32
  mut loaded_event_count : Int32
  source_events : Array[OpenLineageEvent]
  source_event_indices : Map[String, Array[Int32]]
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
