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
priv enum IdentityFacetKind {
  NoIdentityFacet
  ParentRunIdentityFacet
  JobDependenciesIdentityFacet
  LineageIdentityFacet
}

///|
fn shallow_copy_json_map(values : Map[String, Json]) -> Map[String, Json] {
  let result : Map[String, Json] = Map([])
  for key, value in values {
    result.set(key, value)
  }
  result
}

///|
fn canonical_uuid_json(value : Json) -> Json {
  match value {
    String(text) =>
      if looks_like_uuid(text) {
        Json::string(canonical_run_id(text))
      } else {
        value
      }
    _ => value
  }
}

///|
fn identity_facet_schema_matches(
  schema_url : String,
  schema_file : String,
) -> Bool {
  schema_url.has_prefix("https://openlineage.io/spec/facets/") &&
  (
    schema_url.contains("/\{schema_file}.json#") ||
    schema_url.has_suffix("/\{schema_file}.json")
  )
}

///|
fn identity_facet_kind(facet : Map[String, Json]) -> IdentityFacetKind {
  match facet.get("_schemaURL") {
    Some(String(schema_url)) =>
      if identity_facet_schema_matches(schema_url, "ParentRunFacet") {
        ParentRunIdentityFacet
      } else if identity_facet_schema_matches(
          schema_url, "JobDependenciesRunFacet",
        ) {
        JobDependenciesIdentityFacet
      } else if identity_facet_schema_matches(schema_url, "LineageFacet") {
        LineageIdentityFacet
      } else {
        NoIdentityFacet
      }
    _ => NoIdentityFacet
  }
}

///|
fn canonicalize_identity_facet_map(
  facets : Map[String, Json],
) -> Map[String, Json] {
  let result : Map[String, Json] = Map([])
  for key, value in facets {
    result.set(key, canonicalize_identity_facet_value(value))
  }
  result
}

///|
fn canonicalize_identity_facet_value(value : Json) -> Json {
  match value {
    Object(facet) =>
      match identity_facet_kind(facet) {
        ParentRunIdentityFacet =>
          Json::object(canonicalize_parent_run_facet(facet))
        JobDependenciesIdentityFacet =>
          Json::object(canonicalize_job_dependencies_facet(facet))
        LineageIdentityFacet => canonicalize_lineage_run_ids(value)
        NoIdentityFacet => value
      }
    _ => value
  }
}

///|
fn canonicalize_facets_field(owner : Map[String, Json], key : String) -> Unit {
  match owner.get(key) {
    Some(Object(facets)) =>
      owner.set(key, Json::object(canonicalize_identity_facet_map(facets)))
    _ => ()
  }
}

///|
fn canonicalize_nested_run_reference(
  owner : Map[String, Json],
  key : String,
) -> Unit {
  match owner.get(key) {
    Some(Object(run)) => {
      let copied = shallow_copy_json_map(run)
      match copied.get("runId") {
        Some(value) => copied.set("runId", canonical_uuid_json(value))
        None => ()
      }
      canonicalize_facets_field(copied, "facets")
      owner.set(key, Json::object(copied))
    }
    _ => ()
  }
}

///|
fn canonicalize_nested_facet_holder(
  owner : Map[String, Json],
  key : String,
) -> Unit {
  match owner.get(key) {
    Some(Object(holder)) => {
      let copied = shallow_copy_json_map(holder)
      canonicalize_facets_field(copied, "facets")
      owner.set(key, Json::object(copied))
    }
    _ => ()
  }
}

///|
fn canonicalize_parent_run_facet(
  facet : Map[String, Json],
) -> Map[String, Json] {
  let result = shallow_copy_json_map(facet)
  canonicalize_nested_run_reference(result, "run")
  canonicalize_nested_facet_holder(result, "job")
  match result.get("root") {
    Some(Object(root)) => {
      let copied = shallow_copy_json_map(root)
      canonicalize_nested_run_reference(copied, "run")
      canonicalize_nested_facet_holder(copied, "job")
      result.set("root", Json::object(copied))
    }
    _ => ()
  }
  result
}

///|
fn canonicalize_job_dependency(value : Json) -> Json {
  match value {
    Object(dependency) => {
      let copied = shallow_copy_json_map(dependency)
      canonicalize_nested_run_reference(copied, "run")
      Json::object(copied)
    }
    _ => value
  }
}

///|
fn canonicalize_job_dependency_array(value : Json) -> Json {
  match value {
    Array(values) => {
      let result = []
      for dependency in values {
        result.push(canonicalize_job_dependency(dependency))
      }
      Json::array(result)
    }
    _ => value
  }
}

///|
fn canonicalize_job_dependencies_facet(
  facet : Map[String, Json],
) -> Map[String, Json] {
  let result = shallow_copy_json_map(facet)
  match result.get("upstream") {
    Some(value) =>
      result.set("upstream", canonicalize_job_dependency_array(value))
    None => ()
  }
  match result.get("downstream") {
    Some(value) =>
      result.set("downstream", canonicalize_job_dependency_array(value))
    None => ()
  }
  result
}

///|
fn canonicalize_lineage_run_ids(value : Json) -> Json {
  match value {
    Object(values) => {
      let result : Map[String, Json] = Map([])
      for key, child in values {
        if key == "runId" {
          result.set(key, canonical_uuid_json(child))
        } else {
          result.set(key, canonicalize_lineage_run_ids(child))
        }
      }
      Json::object(result)
    }
    Array(values) => {
      let result = []
      for child in values {
        result.push(canonicalize_lineage_run_ids(child))
      }
      Json::array(result)
    }
    _ => value
  }
}

///|
fn canonicalize_identity_dataset_ref(value : DatasetRef) -> DatasetRef {
  {
    id: value.id,
    schema: value.schema,
    facets: canonicalize_identity_facet_map(value.facets),
    input_facets: canonicalize_identity_facet_map(value.input_facets),
    output_facets: canonicalize_identity_facet_map(value.output_facets),
    extensions: value.extensions,
    has_facets: value.has_facets,
    has_input_facets: value.has_input_facets,
    has_output_facets: value.has_output_facets,
  }
}

///|
fn canonical_run_event_identity(value : LineageEvent) -> LineageEvent {
  let inputs = []
  for input in value.inputs {
    inputs.push(canonicalize_identity_dataset_ref(input))
  }
  let outputs = []
  for output in value.outputs {
    outputs.push(canonicalize_identity_dataset_ref(output))
  }
  {
    event_time: value.event_time,
    producer: value.producer,
    schema_url: value.schema_url,
    state: value.state,
    run_id: canonical_run_id(value.run_id),
    job: value.job,
    inputs,
    outputs,
    run_facets: canonicalize_identity_facet_map(value.run_facets),
    job_facets: canonicalize_identity_facet_map(value.job_facets),
    extensions: value.extensions,
    run_extensions: value.run_extensions,
    job_extensions: value.job_extensions,
    has_run_facets: value.has_run_facets,
    has_job_facets: value.has_job_facets,
    has_inputs: value.has_inputs,
    has_outputs: value.has_outputs,
  }
}

///|
fn canonical_dataset_event_identity(value : DatasetEvent) -> DatasetEvent {
  {
    event_time: value.event_time,
    producer: value.producer,
    schema_url: value.schema_url,
    dataset: canonicalize_identity_dataset_ref(value.dataset),
    extensions: value.extensions,
  }
}

///|
fn canonical_job_event_identity(value : JobEvent) -> JobEvent {
  let inputs = []
  for input in value.inputs {
    inputs.push(canonicalize_identity_dataset_ref(input))
  }
  let outputs = []
  for output in value.outputs {
    outputs.push(canonicalize_identity_dataset_ref(output))
  }
  {
    event_time: value.event_time,
    producer: value.producer,
    schema_url: value.schema_url,
    job: value.job,
    job_facets: canonicalize_identity_facet_map(value.job_facets),
    inputs,
    outputs,
    extensions: value.extensions,
    job_extensions: value.job_extensions,
    has_job_facets: value.has_job_facets,
    has_inputs: value.has_inputs,
    has_outputs: value.has_outputs,
  }
}

///|
fn event_identity_view(event : OpenLineageEvent) -> OpenLineageEvent {
  match event {
    Run(value) => Run(canonical_run_event_identity(value))
    Dataset(value) => Dataset(canonical_dataset_event_identity(value))
    Job(value) => Job(canonical_job_event_identity(value))
  }
}

///|
fn openlineage_event_exact_equal(
  left : OpenLineageEvent,
  right : OpenLineageEvent,
) -> Bool {
  json_exact_equal(
    encode_openlineage_event(event_identity_view(left)),
    encode_openlineage_event(event_identity_view(right)),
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
  dedup_hash_json(
    DEDUP_HASH_OFFSET,
    encode_openlineage_event(event_identity_view(event)),
  ).to_string(radix=16)
}

///|
fn source_event_bucket_key(event : OpenLineageEvent) -> String {
  let base = match event {
    Run(value) => {
      let event_time = value.event_time
      let state = value.state.event_type()
      let run_id = canonical_run_id(value.run_id)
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
fn canonical_run_id(run_id : String) -> String {
  let output = StringBuilder()
  for char in run_id {
    let code = char.to_int()
    if code >= 65 && code <= 70 {
      output.write_char((code + 32).unsafe_to_char())
    } else {
      output.write_char(char)
    }
  }
  output.to_string()
}

///|
fn add_unique_run_id(record : JobRecord, run_id : String) -> Unit {
  let key = canonical_run_id(run_id)
  if record.run_indices.get(key) is None {
    record.run_indices.set(key, true)
    record.run_ids.push(run_id)
  }
}

///|
fn job_lookup_key(id : JobId) -> String {
  let namespace_id = id.namespace_id()
  "\{namespace_id.length()}:\{namespace_id}:\{id.name()}"
}

///|
fn run_lookup_key(run_id : String) -> String {
  canonical_run_id(run_id)
}

///|
fn find_job(graph : LineageGraph, id : JobId) -> Int32 {
  match graph.job_indices.get(job_lookup_key(id)) {
    Some(index) => index
    None => -1
  }
}

///|
fn find_run_any(graph : LineageGraph, run_id : String) -> Int32 {
  match graph.run_indices.get(run_lookup_key(run_id)) {
    Some(index) => index
    None => -1
  }
}

///|
fn find_run(graph : LineageGraph, run_id : String, job : JobId) -> Int32 {
  let index = find_run_any(graph, run_id)
  if index >= 0 && graph.runs[index].job == job {
    index
  } else {
    -1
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
  let run_index = find_run_any(graph, event.run_id)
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
    graph.run_indices.set(run_lookup_key(event.run_id), new_run_index)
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
