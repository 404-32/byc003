///|
const ADAPTER_TRANSACTION_SCHEMA : String = "moonlineage.adapter-transaction.v1"

///|
const MAX_TRANSACTION_MANIFEST_BYTES : Int64 = 1_048_576

///|
priv struct AdapterTransactionOutput {
  output : String
  backup : String
  stage : String
  existed : Bool
}

///|
priv struct AdapterTransaction {
  run_id : String
  manifest_path : String
  parquet : AdapterTransactionOutput
  events : AdapterTransactionOutput
  published : Bool
}

///|
fn transaction_nonempty_env(name : String) -> String? {
  match @env.get_env_var(name) {
    Some(value) => if value.is_empty() { None } else { Some(value) }
    None => None
  }
}

///|
fn transaction_temp_dir() -> String? {
  if @path.sep == '\\' {
    match transaction_nonempty_env("TEMP") {
      Some(value) => Some(value)
      None =>
        match transaction_nonempty_env("TMP") {
          Some(value) => Some(value)
          None => None
        }
    }
  } else {
    match transaction_nonempty_env("TMPDIR") {
      Some(value) => Some(value)
      None => Some("/tmp")
    }
  }
}

///|
fn transaction_run_id_is_safe(value : String) -> Bool {
  if value.is_empty() || value.length() > 128 {
    return false
  }
  for char in value {
    if !(char.is_ascii_alphabetic() ||
      char.is_ascii_digit() ||
      char == '-' ||
      char == '_') {
      return false
    }
  }
  true
}

///|
fn transaction_run_id_is_uuid(value : String) -> Bool {
  if value.length() != 36 {
    return false
  }
  let units = value.code_units()
  let mut index = 0
  while index < 36 {
    let unit = units[index]
    let hyphen = index == 8 || index == 13 || index == 18 || index == 23
    if hyphen {
      if unit.to_int() != 45 {
        return false
      }
    } else if !((unit.to_int() >= 48 && unit.to_int() <= 57) ||
      (unit.to_int() >= 65 && unit.to_int() <= 70) ||
      (unit.to_int() >= 97 && unit.to_int() <= 102)) {
      return false
    }
    index += 1
  }
  true
}

///|
fn transaction_run_id_key(value : String) -> String {
  if !transaction_run_id_is_uuid(value) {
    return value
  }
  transaction_lock_casefold(value)
}

///|
fn transaction_manifest_path_for_run(run_id : String) -> Result[String, String] {
  if !transaction_run_id_is_safe(run_id) {
    return Err("invalid transaction run id")
  }
  match transaction_temp_dir() {
    None => Err("cannot determine the system temporary directory")
    Some(directory) =>
      Ok(
        @path.Path(directory)
        .join(
          @path.Path(
            "moonlineage-adapter-\{transaction_run_id_key(run_id)}.txn.json",
          ),
        )
        .to_string(),
      )
  }
}

///|
fn transaction_output_json(entry : AdapterTransactionOutput) -> Json {
  Json::object({
    "output": Json::string(entry.output),
    "backup": Json::string(entry.backup),
    "stage": Json::string(entry.stage),
    "existed": Json::boolean(entry.existed),
  })
}

///|
fn transaction_json(transaction : AdapterTransaction) -> Json {
  let phase = if transaction.published { "published" } else { "prepared" }
  Json::object({
    "schema": Json::string(ADAPTER_TRANSACTION_SCHEMA),
    "runId": Json::string(transaction.run_id),
    "phase": Json::string(phase),
    "parquet": transaction_output_json(transaction.parquet),
    "events": transaction_output_json(transaction.events),
  })
}

///|
fn transaction_required_string(
  object : Map[String, Json],
  key : String,
  path : String,
) -> Result[String, String] {
  match object.get(key) {
    Some(String(value)) => Ok(value)
    Some(_) => Err("\{path}.\{key}: expected string")
    None => Err("\{path}.\{key}: missing required field")
  }
}

///|
fn transaction_required_bool(
  object : Map[String, Json],
  key : String,
  path : String,
) -> Result[Bool, String] {
  match object.get(key) {
    Some(True) => Ok(true)
    Some(False) => Ok(false)
    Some(_) => Err("\{path}.\{key}: expected boolean")
    None => Err("\{path}.\{key}: missing required field")
  }
}

///|
fn transaction_path_is_resolved(path : String) -> Bool {
  if path.is_empty() {
    return false
  }
  let resolved = @path.Path(path).resolve() catch { _ => return false }
  normalize_temp_case(resolved.to_string()) == normalize_temp_case(path)
}

///|
fn transaction_path_key(path : String) -> String {
  let resolved = @path.Path(path).resolve() catch {
    _ => @path.Path(path).normalize()
  }
  normalize_temp_case(resolved.to_string())
}

///|
fn transaction_lock_casefold(value : String) -> String {
  let result = StringBuilder()
  for char in value {
    result.write_char(char.to_ascii_lowercase())
  }
  result.to_string()
}

///|
fn is_coordination_lock_basename(name : String) -> Bool {
  let lowered = transaction_lock_casefold(name)
  let prefixes = ["moonlineage-adapter-output-", "moonlineage-snapshot-output-"]
  for prefix in prefixes {
    if lowered.has_prefix(prefix) && lowered.has_suffix(".lock") {
      let middle_length = lowered.length() - prefix.length() - 5
      if middle_length >= 1 && middle_length <= 4 {
        let mut valid = true
        let mut index = prefix.length()
        let end = prefix.length() + middle_length
        while index < end {
          let unit = lowered.code_unit_at(index).to_int()
          if !((unit >= 48 && unit <= 57) || (unit >= 97 && unit <= 102)) {
            valid = false
            break
          }
          index += 1
        }
        if valid {
          return true
        }
      }
    }
  }
  if lowered.has_prefix("moonlineage-adapter-") &&
    lowered.has_suffix(".txn.json") {
    let middle_length = lowered.length() - 20 - 9
    if middle_length >= 1 && middle_length <= 128 {
      let mut valid = true
      let mut index = 20
      let end = 20 + middle_length
      while index < end {
        let unit = lowered.code_unit_at(index).to_int()
        if !((unit >= 48 && unit <= 57) ||
          (unit >= 97 && unit <= 122) ||
          unit == 45 ||
          unit == 95) {
          valid = false
          break
        }
        index += 1
      }
      if valid {
        return true
      }
    }
  }
  if lowered.has_prefix(".moonlineage-txn-") && lowered.has_suffix(".tmp") {
    return true
  }
  false
}

///|
async fn transaction_lock_identity(path : String) -> String {
  let raw = @path.Path(path)
  let parent = raw.dirname().to_string()
  let parent_real = @fs.realpath(parent) catch {
    _ => {
      let resolved_parent = @path.Path(parent).resolve() catch {
        _ => @path.Path(parent).normalize()
      }
      resolved_parent.to_string()
    }
  }
  // Lock at directory granularity so OS case and normalization aliases of
  // either output cannot acquire different locks.
  transaction_lock_casefold(parent_real)
}

///|
fn transaction_lock_shard(value : String) -> String {
  let mut hash = 14695981039346656037UL
  for unit in value.code_units() {
    hash = (hash ^ unit.to_uint64()) * 1099511628211UL
  }
  (hash % 4096UL).to_string(radix=16)
}

///|
fn close_adapter_output_locks(files : Array[@fs.File]) -> Unit {
  for file in files {
    file.unlock()
    file.close()
  }
}

///|
async fn acquire_adapter_output_locks(
  parquet_output : String,
  events_output : String,
) -> Result[Array[@fs.File], String] {
  if is_coordination_lock_basename(
      @path.Path(parquet_output).basename().to_owned(),
    ) ||
    is_coordination_lock_basename(
      @path.Path(events_output).basename().to_owned(),
    ) {
    return Err("output path collides with the adapter coordination lock")
  }
  let parquet_identity = transaction_lock_identity(parquet_output)
  let events_identity = transaction_lock_identity(events_output)
  let parquet_shard = transaction_lock_shard(parquet_identity)
  let events_shard = transaction_lock_shard(events_identity)
  let shards = if parquet_shard == events_shard {
    [parquet_shard]
  } else if parquet_shard < events_shard {
    [parquet_shard, events_shard]
  } else {
    [events_shard, parquet_shard]
  }
  let directory = match transaction_temp_dir() {
    None => return Err("cannot determine the system temporary directory")
    Some(value) => value
  }
  let lock_paths : Array[String] = []
  for shard in shards {
    let lock_path = @path.Path(directory)
      .join(@path.Path("moonlineage-adapter-output-\{shard}.lock"))
      .to_string()
    if @adapter.paths_are_equivalent(lock_path, parquet_output) ||
      @adapter.paths_are_equivalent(lock_path, events_output) {
      return Err("output path collides with the adapter coordination lock")
    }
    lock_paths.push(lock_path)
  }
  let locks : Array[@fs.File] = []
  for lock_path in lock_paths {
    let file = @fs.open(
      lock_path,
      mode=@fs.Mode::ReadOnly,
      create_mode=@fs.CreateMode::OpenOrCreate,
    ) catch {
      _ => {
        close_adapter_output_locks(locks)
        return Err("cannot open the adapter output coordination lock")
      }
    }
    file.lock(@fs.Lock::Exclusive) catch {
      _ => {
        file.close()
        close_adapter_output_locks(locks)
        return Err("cannot lock the adapter output paths")
      }
    }
    locks.push(file)
  }
  Ok(locks)
}

///|
fn transaction_paths_pairwise_distinct(paths : Array[String]) -> Bool {
  let seen : Map[String, Bool] = Map([])
  for path in paths {
    if !path.is_empty() {
      let key = transaction_path_key(path)
      if seen.get(key) is Some(_) {
        return false
      }
      seen.set(key, true)
    }
  }
  true
}

///|
async fn validate_transaction_paths_distinct_os(
  paths : Array[String],
  message : String,
) -> Result[Unit, String] {
  let mut left = 0
  while left < paths.length() {
    if !paths[left].is_empty() {
      let mut right = left + 1
      while right < paths.length() {
        if !paths[right].is_empty() &&
          @adapter.paths_are_equivalent(paths[left], paths[right]) {
          return Err(message)
        }
        right += 1
      }
    }
    left += 1
  }
  Ok(())
}

///|
async fn find_overlapping_transaction(
  parquet_output : String,
  events_output : String,
  current_run_id : String,
) -> Result[String?, String] {
  let directory = match transaction_temp_dir() {
    None => return Err("cannot determine the system temporary directory")
    Some(value) => value
  }
  let entries = @fs.opendir(directory) catch {
    error => return Err("cannot inspect transaction manifests: \{error}")
  }
  defer entries.close()
  let prefix = "moonlineage-adapter-"
  let suffix = ".txn.json"
  let current_name = "\{prefix}\{transaction_run_id_key(current_run_id)}\{suffix}"
  while true {
    let entry = match entries.next(include_hidden=true) {
      Some(value) => value
      None => break
    }
    let name = entry.name
    if name == current_name ||
      !name.has_prefix(prefix) ||
      !name.has_suffix(suffix) {
      continue
    }
    let path = @path.Path(directory).join(@path.Path(name)).to_string()
    let text = match read_transaction_manifest_text(name, path) {
      Ok(value) => value
      Err(_) => continue
    }
    match @moonlineage.validate_json_nesting(text) {
      Ok(_) => ()
      Err(_) => continue
    }
    let value = @json.parse(text, reject_duplicate_keys=true) catch {
      _ => continue
    }
    let transaction = match decode_adapter_transaction(value) {
      Ok(value) => value
      Err(_) => continue
    }
    let expected_name = "\{prefix}\{transaction_run_id_key(transaction.run_id)}\{suffix}"
    if transaction_lock_casefold(name) !=
      transaction_lock_casefold(expected_name) {
      continue
    }
    let referenced = [
      transaction.parquet.output,
      transaction.parquet.backup,
      transaction.parquet.stage,
      transaction.events.output,
      transaction.events.backup,
      transaction.events.stage,
    ]
    for path in referenced {
      if !path.is_empty() &&
        (
          @adapter.paths_are_equivalent(parquet_output, path) ||
          @adapter.paths_are_equivalent(events_output, path)
        ) {
        return Ok(Some(transaction.run_id))
      }
    }
  }
  Ok(None)
}
