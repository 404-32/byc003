///|
const ADAPTER_TRANSACTION_SCHEMA : String = "moonlineage.adapter-transaction.v1"

///|
const MAX_TRANSACTION_MANIFEST_BYTES : Int64 = 1_048_576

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
  let current_name = "\{prefix}\{current_run_id}\{suffix}"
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
    if normalize_temp_case(name) !=
      normalize_temp_case("\{prefix}\{transaction.run_id}\{suffix}") {
      continue
    }
    if @adapter.paths_are_equivalent(parquet_output, transaction.parquet.output) ||
      @adapter.paths_are_equivalent(parquet_output, transaction.events.output) ||
      @adapter.paths_are_equivalent(events_output, transaction.parquet.output) ||
      @adapter.paths_are_equivalent(events_output, transaction.events.output) {
      return Ok(Some(transaction.run_id))
    }
  }
  Ok(None)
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
  if !transaction_paths_pairwise_distinct([
      parquet.output,
      parquet.backup,
      events.output,
      events.backup,
    ]) {
    return Err("$: transaction outputs and backups must use distinct paths")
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
      if transaction_path_key(value) == transaction_path_key(candidate) {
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
    permission=0o600,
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
  if !transaction_paths_pairwise_distinct([manifest_path, parquet, events]) {
    return Err("transaction manifest and output paths must use distinct paths")
  }
  match
    validate_transaction_paths_distinct_os(
      [manifest_path, parquet, events],
      "transaction manifest and output paths must use distinct paths",
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  match find_overlapping_transaction(parquet, events, run_id) {
    Ok(Some(other_run_id)) =>
      return Err(
        "incomplete transaction exists for run \{other_run_id}; run recover \{other_run_id} first",
      )
    Ok(None) => ()
    Err(message) => return Err(message)
  }
  let parquet_existed = @fs.exists(parquet) catch {
    _ => return Err("cannot inspect Parquet output: \{parquet}")
  }
  let events_existed = @fs.exists(events) catch {
    _ => return Err("cannot inspect event output: \{events}")
  }
  let reserved = [parquet, events, manifest_path]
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
  match
    validate_transaction_paths_distinct_os(
      [
        manifest_path,
        transaction.parquet.output,
        transaction.parquet.backup,
        transaction.events.output,
        transaction.events.backup,
      ],
      "transaction outputs and backups must use distinct paths",
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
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
async fn read_transaction_manifest_text(
  run_id : String,
  manifest_path : String,
) -> Result[String, String] {
  let path_kind = @fs.kind(manifest_path) catch {
    _ => return Err("no recoverable transaction manifest for run \{run_id}")
  }
  if path_kind != @fs.FileKind::Regular {
    return Err("invalid transaction manifest: expected a regular file")
  }
  let initial_realpath = @fs.realpath(manifest_path) catch {
    _ => return Err("no recoverable transaction manifest for run \{run_id}")
  }
  let file = @fs.open(manifest_path, mode=@fs.Mode::ReadOnly) catch {
    _ => return Err("no recoverable transaction manifest for run \{run_id}")
  }
  defer file.close()
  if file.kind() != @fs.FileKind::Regular {
    return Err("invalid transaction manifest: expected a regular file")
  }
  let opened_realpath = @fs.realpath(manifest_path) catch {
    _ =>
      return Err("invalid transaction manifest: manifest changed while opening")
  }
  if normalize_temp_case(opened_realpath) !=
    normalize_temp_case(initial_realpath) {
    return Err("invalid transaction manifest: manifest changed while opening")
  }
  file.lock(@fs.Lock::Shared) catch {
    _ => return Err("invalid transaction manifest: cannot lock manifest")
  }
  let size = file.size() catch {
    _ => return Err("invalid transaction manifest: cannot inspect manifest")
  }
  if size > MAX_TRANSACTION_MANIFEST_BYTES {
    return Err(
      "invalid transaction manifest: input exceeds the 1048576-byte limit (actual: \{size} bytes)",
    )
  }
  let before_mtime = file.mtime() catch {
    _ => return Err("invalid transaction manifest: cannot inspect manifest")
  }
  let path_size = @fs.file_size(manifest_path) catch {
    _ => return Err("invalid transaction manifest: manifest path changed")
  }
  let path_mtime = @fs.mtime(manifest_path) catch {
    _ => return Err("invalid transaction manifest: manifest path changed")
  }
  if path_size != size || path_mtime != before_mtime {
    return Err("invalid transaction manifest: manifest path changed")
  }
  let bytes = file.read_exactly(size.to_int()) catch {
    _ => return Err("invalid transaction manifest: cannot read manifest")
  }
  let text = @utf8.decode(bytes) catch {
    _ => return Err("invalid transaction manifest: malformed UTF-8")
  }
  let after_size = file.size() catch {
    _ => return Err("invalid transaction manifest: cannot inspect manifest")
  }
  let after_mtime = file.mtime() catch {
    _ => return Err("invalid transaction manifest: cannot inspect manifest")
  }
  let after_realpath = @fs.realpath(manifest_path) catch {
    _ =>
      return Err("invalid transaction manifest: manifest changed while reading")
  }
  let after_path_size = @fs.file_size(manifest_path) catch {
    _ =>
      return Err("invalid transaction manifest: manifest changed while reading")
  }
  let after_path_mtime = @fs.mtime(manifest_path) catch {
    _ =>
      return Err("invalid transaction manifest: manifest changed while reading")
  }
  if after_size != size ||
    after_mtime != before_mtime ||
    after_path_size != size ||
    after_path_mtime != before_mtime ||
    normalize_temp_case(after_realpath) != normalize_temp_case(initial_realpath) {
    return Err("invalid transaction manifest: manifest changed while reading")
  }
  Ok(text)
}

///|
async fn recover_adapter_transaction(run_id : String) -> Result[String, String] {
  let manifest_path = match transaction_manifest_path_for_run(run_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let text = match read_transaction_manifest_text(run_id, manifest_path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  match @moonlineage.validate_json_nesting(text) {
    Ok(_) => ()
    Err(message) => return Err("invalid transaction manifest: \{message}")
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
  if !transaction_paths_pairwise_distinct([
      manifest_path,
      with_manifest.parquet.output,
      with_manifest.parquet.backup,
      with_manifest.events.output,
      with_manifest.events.backup,
    ]) {
    return Err(
      "invalid transaction manifest: transaction paths collide with the transaction manifest",
    )
  }
  match
    validate_transaction_paths_distinct_os(
      [
        manifest_path,
        with_manifest.parquet.output,
        with_manifest.parquet.backup,
        with_manifest.events.output,
        with_manifest.events.backup,
      ],
      "invalid transaction manifest: transaction paths must use distinct paths",
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let output_locks = match
    acquire_adapter_output_locks(
      with_manifest.parquet.output,
      with_manifest.events.output,
    ) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  defer close_adapter_output_locks(output_locks)
  match rollback_adapter_transaction(with_manifest) {
    Ok(_) => Ok(manifest_path)
    Err(message) => Err(message)
  }
}
