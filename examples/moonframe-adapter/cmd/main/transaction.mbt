///|
const ADAPTER_TRANSACTION_SCHEMA : String = "moonlineage.adapter-transaction.v1"

///|
priv struct AdapterTransactionOutput {
  output : String
  backup : String
  existed : Bool
}

///|
priv struct AdapterTransaction {
  run_id : String
  manifest_path : String
  parquet : AdapterTransactionOutput
  events : AdapterTransactionOutput
}

///|
fn transaction_temp_dir() -> String? {
  if @path.sep == '\\' {
    match @env.get_env_var("TEMP") {
      Some(value) => Some(value)
      None =>
        match @env.get_env_var("TMP") {
          Some(value) => Some(value)
          None => None
        }
    }
  } else {
    match @env.get_env_var("TMPDIR") {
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
fn transaction_manifest_path_for_run(run_id : String) -> Result[String, String] {
  if !transaction_run_id_is_safe(run_id) {
    return Err("invalid transaction run id")
  }
  match transaction_temp_dir() {
    None => Err("cannot determine the system temporary directory")
    Some(directory) =>
      Ok(
        @path.Path(directory)
        .join(@path.Path("moonlineage-adapter-\{run_id}.txn.json"))
        .to_string(),
      )
  }
}

///|
fn transaction_output_json(entry : AdapterTransactionOutput) -> Json {
  Json::object({
    "output": Json::string(entry.output),
    "backup": Json::string(entry.backup),
    "existed": Json::boolean(entry.existed),
  })
}

///|
fn transaction_json(transaction : AdapterTransaction) -> Json {
  Json::object({
    "schema": Json::string(ADAPTER_TRANSACTION_SCHEMA),
    "runId": Json::string(transaction.run_id),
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
fn transaction_paths_share_parent(left : String, right : String) -> Bool {
  let left_parent = @path.Path(left).dirname().resolve() catch {
      _ => return false
    }
  let right_parent = @path.Path(right).dirname().resolve() catch {
      _ => return false
    }
  normalize_temp_case(left_parent.to_string()) ==
  normalize_temp_case(right_parent.to_string())
}

///|
fn decode_transaction_output(
  value : Json,
  path : String,
) -> Result[AdapterTransactionOutput, String] {
  let object = match value {
    Object(value) => value
    _ => return Err("\{path}: expected object")
  }
  let output = match transaction_required_string(object, "output", path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let backup = match transaction_required_string(object, "backup", path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let existed = match transaction_required_bool(object, "existed", path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !transaction_path_is_resolved(output) {
    return Err("\{path}.output: expected a resolved absolute path")
  }
  if existed {
    if backup.is_empty() ||
      !transaction_path_is_resolved(backup) ||
      normalize_temp_case(backup) == normalize_temp_case(output) ||
      !transaction_paths_share_parent(output, backup) {
      return Err("\{path}.backup: invalid backup path")
    }
  } else if !backup.is_empty() {
    return Err("\{path}.backup: must be empty when existed is false")
  }
  Ok({ output, backup, existed, })
}

///|
fn decode_adapter_transaction(
  value : Json,
) -> Result[AdapterTransaction, String] {
  let object = match value {
    Object(value) => value
    _ => return Err("$: expected transaction object")
  }
  let schema = match transaction_required_string(object, "schema", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if schema != ADAPTER_TRANSACTION_SCHEMA {
    return Err("$.schema: unsupported adapter transaction schema")
  }
  let run_id = match transaction_required_string(object, "runId", "$") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if !transaction_run_id_is_safe(run_id) {
    return Err("$.runId: invalid transaction run id")
  }
  let parquet_json = match object.get("parquet") {
    Some(value) => value
    None => return Err("$.parquet: missing required field")
  }
  let parquet = match decode_transaction_output(parquet_json, "$.parquet") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let events_json = match object.get("events") {
    Some(value) => value
    None => return Err("$.events: missing required field")
  }
  let events = match decode_transaction_output(events_json, "$.events") {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if normalize_temp_case(parquet.output) == normalize_temp_case(events.output) {
    return Err("$: transaction outputs must be distinct")
  }
  if parquet.existed &&
    events.existed &&
    normalize_temp_case(parquet.backup) == normalize_temp_case(events.backup) {
    return Err("$: transaction backups must be distinct")
  }
  Ok({ run_id, manifest_path: "", parquet, events, })
}

///|
async fn choose_transaction_backup_path(
  output_path : String,
  reserved : Array[String],
) -> Result[String, String] {
  let mut attempt = 0
  while attempt < 128 {
    let resolved = @path.Path(atomic_temp_path(output_path, attempt)).resolve() catch {
      _ => return Err("cannot resolve a transaction backup path")
    }
    let candidate = resolved.to_string()
    let mut conflict = false
    for value in reserved {
      if normalize_temp_case(value) == normalize_temp_case(candidate) {
        conflict = true
      }
    }
    if !conflict {
      let exists = @fs.exists(candidate) catch { _ => true }
      if !exists {
        return Ok(candidate)
      }
    }
    attempt += 1
  }
  Err("cannot allocate a transaction backup path")
}

///|
async fn create_transaction_manifest(
  transaction : AdapterTransaction,
) -> Result[Unit, String] {
  let text = transaction_json(transaction).stringify(indent=2)
  let directory = @path.Path(transaction.manifest_path).dirname().to_string()
  let temporary = @path.Path(directory)
    .join(@path.Path(".moonlineage-txn-\{random_suffix()}.tmp"))
    .to_string()
  @fs.write_text(
    temporary,
    text,
    sync=@fs.Full,
    create_mode=@fs.CreateMode::CreateNew,
  ) catch {
    error => return Err("cannot write transaction manifest: \{error}")
  }
  @fs.rename(temporary, transaction.manifest_path, replace=false) catch {
    error => {
      @fs.remove(temporary, allow_missing=true) catch {
        _ => ()
      }
      return Err(
        "transaction manifest already exists or cannot be published: \{error}",
      )
    }
  }
  Ok(())
}

///|
async fn prepare_adapter_transaction(
  run_id : String,
  parquet_output : String,
  events_output : String,
) -> Result[AdapterTransaction, String] {
  let manifest_path = match transaction_manifest_path_for_run(run_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if (@fs.exists(manifest_path) catch { _ => true }) {
    return Err(
      "incomplete transaction exists for run \{run_id}; run recover \{run_id} first",
    )
  }
  let parquet_resolved = @path.Path(parquet_output).resolve() catch {
    _ => return Err("Parquet output path cannot be resolved: \{parquet_output}")
  }
  let events_resolved = @path.Path(events_output).resolve() catch {
    _ => return Err("event output path cannot be resolved: \{events_output}")
  }
  let parquet = parquet_resolved.to_string()
  let events = events_resolved.to_string()
  let parquet_existed = @fs.exists(parquet) catch {
    _ => return Err("cannot inspect Parquet output: \{parquet}")
  }
  let events_existed = @fs.exists(events) catch {
    _ => return Err("cannot inspect event output: \{events}")
  }
  let reserved = [parquet, events]
  let parquet_backup = if parquet_existed {
    match choose_transaction_backup_path(parquet, reserved) {
      Ok(value) => {
        reserved.push(value)
        value
      }
      Err(message) => return Err(message)
    }
  } else {
    ""
  }
  let events_backup = if events_existed {
    match choose_transaction_backup_path(events, reserved) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
  } else {
    ""
  }
  let transaction = {
    run_id,
    manifest_path,
    parquet: {
      output: parquet,
      backup: parquet_backup,
      existed: parquet_existed,
    },
    events: { output: events, backup: events_backup, existed: events_existed, },
  }
  match create_transaction_manifest(transaction) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  for entry in [transaction.parquet, transaction.events] {
    if entry.existed {
      @fs.rename(entry.output, entry.backup, replace=false) catch {
        error => {
          let outcome = match rollback_adapter_transaction(transaction) {
            Ok(_) =>
              "cannot back up existing output \{entry.output}: \{error}; previous outputs restored"
            Err(rollback_error) =>
              "cannot back up existing output \{entry.output}: \{error}; rollback failed: \{rollback_error}; run recover \{run_id}"
          }
          return Err(outcome)
        }
      }
    }
  }
  Ok(transaction)
}

///|
async fn rollback_adapter_transaction(
  transaction : AdapterTransaction,
) -> Result[Unit, String] {
  for entry in [transaction.parquet, transaction.events] {
    if entry.existed {
      let backup_exists = @fs.exists(entry.backup) catch {
        _ => return Err("cannot inspect transaction backup: \{entry.backup}")
      }
      if backup_exists {
        @fs.rename(entry.backup, entry.output, replace=true) catch {
          error =>
            return Err(
              "cannot restore \{entry.output} from transaction backup: \{error}",
            )
        }
      } else {
        let output_exists = @fs.exists(entry.output) catch { _ => false }
        if !output_exists {
          return Err(
            "cannot recover \{entry.output}: both output and backup are missing",
          )
        }
      }
    } else {
      @fs.remove(entry.output, allow_missing=true) catch {
        error =>
          return Err("cannot remove partial output \{entry.output}: \{error}")
      }
    }
  }
  @fs.remove(transaction.manifest_path, allow_missing=false) catch {
    error => return Err("cannot remove transaction manifest: \{error}")
  }
  Ok(())
}

///|
async fn commit_adapter_transaction(
  transaction : AdapterTransaction,
) -> Result[Unit, String] {
  @fs.remove(transaction.manifest_path, allow_missing=false) catch {
    error => return Err("cannot finalize transaction manifest: \{error}")
  }
  for entry in [transaction.parquet, transaction.events] {
    if entry.existed {
      @fs.remove(entry.backup, allow_missing=true) catch {
        _ => ()
      }
    }
  }
  Ok(())
}

///|
async fn recover_adapter_transaction(run_id : String) -> Result[String, String] {
  let manifest_path = match transaction_manifest_path_for_run(run_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let text = @fs.read_text(manifest_path) catch {
    _ => return Err("no recoverable transaction manifest for run \{run_id}")
  }
  let value = @json.parse(text, reject_duplicate_keys=true) catch {
    error => return Err("invalid transaction manifest: \{error}")
  }
  let transaction = match decode_adapter_transaction(value) {
    Ok(value) => value
    Err(message) => return Err("invalid transaction manifest: \{message}")
  }
  if transaction.run_id != run_id {
    return Err("transaction manifest run id does not match the requested run")
  }
  let with_manifest = {
    run_id: transaction.run_id,
    manifest_path,
    parquet: transaction.parquet,
    events: transaction.events,
  }
  match rollback_adapter_transaction(with_manifest) {
    Ok(_) => Ok(manifest_path)
    Err(message) => Err(message)
  }
}
