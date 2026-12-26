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
  let stage = match object.get("stage") {
    None => ""
    Some(String(value)) => value
    Some(_) => return Err("\{path}.stage: expected string")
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
  if !stage.is_empty() &&
    (
      !transaction_path_is_resolved(stage) ||
      normalize_temp_case(stage) == normalize_temp_case(output) ||
      !transaction_paths_share_parent(output, stage)
    ) {
    return Err("\{path}.stage: invalid staging path")
  }
  Ok({ output, backup, stage, existed, })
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
  let published = match object.get("phase") {
    None => false
    Some(String(value)) =>
      if value == "prepared" {
        false
      } else if value == "published" {
        true
      } else {
        return Err("$.phase: expected prepared or published")
      }
    Some(_) => return Err("$.phase: expected string")
  }
  if !transaction_paths_pairwise_distinct([
      parquet.output,
      parquet.backup,
      parquet.stage,
      events.output,
      events.backup,
      events.stage,
    ]) {
    return Err(
      "$: transaction outputs and backups must use distinct paths, including staging paths",
    )
  }
  Ok({ run_id, manifest_path: "", parquet, events, published, })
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
async fn update_transaction_manifest(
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
    error => return Err("cannot stage transaction manifest update: \{error}")
  }
  @fs.rename(temporary, transaction.manifest_path, replace=true) catch {
    error => {
      @fs.remove(temporary, allow_missing=true) catch {
        _ => ()
      }
      return Err("cannot publish transaction manifest update: \{error}")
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
      Ok(value) => {
        reserved.push(value)
        value
      }
      Err(message) => return Err(message)
    }
  } else {
    ""
  }
  let parquet_stage = match choose_transaction_backup_path(parquet, reserved) {
    Ok(value) => {
      reserved.push(value)
      value
    }
    Err(message) => return Err(message)
  }
  let events_stage = match choose_transaction_backup_path(events, reserved) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let transaction = {
    run_id,
    manifest_path,
    parquet: {
      output: parquet,
      backup: parquet_backup,
      stage: parquet_stage,
      existed: parquet_existed,
    },
    events: {
      output: events,
      backup: events_backup,
      stage: events_stage,
      existed: events_existed,
    },
    published: false,
  }
  match
    validate_transaction_paths_distinct_os(
      [
        manifest_path,
        transaction.parquet.output,
        transaction.parquet.backup,
        transaction.parquet.stage,
        transaction.events.output,
        transaction.events.backup,
        transaction.events.stage,
      ],
      "transaction outputs and backups must use distinct paths, including staging paths",
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  match create_transaction_manifest(transaction) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  Ok(transaction)
}

///|
async fn copy_transaction_backup(
  source_path : String,
  backup_path : String,
  reserved : Array[String],
) -> Result[Unit, String] {
  let mut attempt = 0
  let mut temporary = ""
  let mut target : @fs.File? = None
  let mut last_error = "no transaction backup staging path was available"
  while attempt < 128 {
    let candidate = atomic_temp_path(backup_path, attempt)
    let candidate_key = transaction_path_key(candidate)
    let mut conflict = false
    for value in reserved {
      if transaction_path_key(value) == candidate_key {
        conflict = true
      }
    }
    if !conflict {
      let created : Result[@fs.File, String] = Ok(
        @fs.create(candidate, allow_existing=false),
      ) catch {
        error => Err(error.to_string())
      }
      match created {
        Ok(file) => {
          temporary = candidate
          target = Some(file)
          break
        }
        Err(message) => last_error = message
      }
    }
    attempt += 1
  }
  if temporary.is_empty() {
    return Err(
      "cannot reserve transaction backup staging path for \{backup_path}: \{last_error}",
    )
  }
  let target_file = target.unwrap()
  let source = @fs.open(source_path, mode=@fs.Mode::ReadOnly) catch {
    error => {
      target_file.close()
      @fs.remove(temporary, allow_missing=true) catch {
        _ => ()
      }
      return Err("cannot open existing output \{source_path}: \{error}")
    }
  }
  if source.kind() != @fs.FileKind::Regular {
    source.close()
    target_file.close()
    @fs.remove(temporary, allow_missing=true) catch {
      _ => ()
    }
    return Err("existing output is not a regular file: \{source_path}")
  }
  while true {
    let next = source.read() catch {
      error => {
        source.close()
        target_file.close()
        @fs.remove(temporary, allow_missing=true) catch {
          _ => ()
        }
        return Err(
          "cannot read existing output \{source_path}: \{@debug.to_string(error)}",
        )
      }
    }
    match next {
      None => break
      Some(chunk) =>
        target_file.write(chunk) catch {
          error => {
            source.close()
            target_file.close()
            @fs.remove(temporary, allow_missing=true) catch {
              _ => ()
            }
            return Err(
              "cannot write transaction backup for \{source_path}: \{@debug.to_string(error)}",
            )
          }
        }
    }
  }
  source.close()
  target_file.sync(only_data=false) catch {
    error => {
      target_file.close()
      @fs.remove(temporary, allow_missing=true) catch {
        _ => ()
      }
      return Err("cannot sync transaction backup for \{source_path}: \{error}")
    }
  }
  target_file.close()
  @fs.rename(temporary, backup_path, replace=false) catch {
    error => {
      @fs.remove(temporary, allow_missing=true) catch {
        _ => ()
      }
      return Err(
        "cannot finalize transaction backup for \{source_path}: \{error}",
      )
    }
  }
  Ok(())
}

///|
async fn remove_transaction_file(path : String) -> Result[Unit, String] {
  if @path.sep == '\\' {
    let exists = @fs.exists(path) catch { _ => false }
    if exists {
      ignore(
        @process.run(
          "attrib.exe",
          ["-R", path],
          stdout=@process.ProcessOutput::Discard,
          stderr=@process.ProcessOutput::Discard,
          no_console_window=true,
        ),
      )
    }
  }
  @fs.remove(path, allow_missing=true) catch {
    error => return Err(error.to_string())
  }
  Ok(())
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
        let restored : Result[Unit, String] = Ok(
          @fs.rename(entry.backup, entry.output, replace=true),
        ) catch {
          error => Err(error.to_string())
        }
        match restored {
          Ok(_) => ()
          Err(initial_error) =>
            if entry.stage.is_empty() {
              return Err(
                "cannot restore \{entry.output} from transaction backup: \{initial_error}",
              )
            } else {
              match remove_transaction_file(entry.stage) {
                Ok(_) => ()
                Err(error) =>
                  return Err(
                    "cannot prepare transaction staging path for rollback \{entry.stage}: \{error}",
                  )
              }
              @fs.rename(entry.output, entry.stage, replace=false) catch {
                error =>
                  return Err(
                    "cannot quarantine replace-blocked output \{entry.output}: \{error}",
                  )
              }
              @fs.rename(entry.backup, entry.output, replace=true) catch {
                error => {
                  @fs.rename(entry.stage, entry.output, replace=true) catch {
                    _ => ()
                  }
                  return Err(
                    "cannot restore \{entry.output} from transaction backup: \{error}",
                  )
                }
              }
            }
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
    if !entry.stage.is_empty() {
      match remove_transaction_file(entry.stage) {
        Ok(_) => ()
        Err(error) =>
          return Err(
            "cannot remove transaction staging file \{entry.stage}: \{error}",
          )
      }
    }
  }
  @fs.remove(transaction.manifest_path, allow_missing=false) catch {
    error => return Err("cannot remove transaction manifest: \{error}")
  }
  Ok(())
}

///|
async fn finalize_published_transaction(
  transaction : AdapterTransaction,
) -> Result[Unit, String] {
  for entry in [transaction.parquet, transaction.events] {
    let kind = @fs.kind(entry.output) catch {
      _ =>
        return Err(
          "published transaction output is missing or inaccessible: \{entry.output}",
        )
    }
    if kind != @fs.FileKind::Regular {
      return Err(
        "published transaction output is not a regular file: \{entry.output}",
      )
    }
  }
  let mut failure : String? = None
  for entry in [transaction.parquet, transaction.events] {
    for path in [entry.stage, entry.backup] {
      if !path.is_empty() {
        match remove_transaction_file(path) {
          Ok(_) => ()
          Err(message) =>
            if failure is None {
              failure = Some(
                "cannot remove published-transaction artifact \{path}: \{message}",
              )
            }
        }
      }
    }
  }
  match failure {
    Some(message) => return Err(message)
    None => ()
  }
  @fs.remove(transaction.manifest_path, allow_missing=false) catch {
    error =>
      return Err(
        "cannot remove published transaction manifest \{transaction.manifest_path}: \{error}",
      )
  }
  Ok(())
}

///|
async fn commit_adapter_transaction(
  transaction : AdapterTransaction,
) -> Result[Array[String], String] {
  let reserved = [
    transaction.manifest_path,
    transaction.parquet.output,
    transaction.parquet.backup,
    transaction.parquet.stage,
    transaction.events.output,
    transaction.events.backup,
    transaction.events.stage,
  ]
  for entry in [transaction.parquet, transaction.events] {
    if entry.existed {
      match copy_transaction_backup(entry.output, entry.backup, reserved) {
        Ok(_) => ()
        Err(message) =>
          return Err(
            "cannot back up existing output \{entry.output}: \{message}",
          )
      }
    }
  }
  for entry in [transaction.parquet, transaction.events] {
    if entry.stage.is_empty() {
      return Err(
        "cannot publish transaction output without a staging path: \{entry.output}",
      )
    }
    let published : Result[Unit, String] = Ok(
      @fs.rename(entry.stage, entry.output, replace=true),
    ) catch {
      error => Err(error.to_string())
    }
    match published {
      Ok(_) => ()
      Err(initial_error) =>
        if !entry.existed {
          return Err(
            "cannot publish \{entry.output} from transaction staging: \{initial_error}",
          )
        } else {
          // On Windows, replacing a read-only destination fails. Move the
          // existing output into its manifest-tracked backup, publish the
          // stage, and let normal commit cleanup remove the old file.
          match remove_transaction_file(entry.backup) {
            Ok(_) => ()
            Err(error) =>
              return Err(
                "cannot publish \{entry.output} from transaction staging: \{initial_error}; cannot prepare transaction backup: \{error}",
              )
          }
          @fs.rename(entry.output, entry.backup, replace=false) catch {
            error =>
              return Err(
                "cannot publish \{entry.output} from transaction staging: \{initial_error}; cannot move existing output: \{error}",
              )
          }
          @fs.rename(entry.stage, entry.output, replace=false) catch {
            error =>
              return Err(
                "cannot publish \{entry.output} from transaction staging after fallback: \{error}",
              )
          }
        }
    }
  }
  let published_transaction = {
    run_id: transaction.run_id,
    manifest_path: transaction.manifest_path,
    parquet: transaction.parquet,
    events: transaction.events,
    published: true,
  }
  match update_transaction_manifest(published_transaction) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let warnings : Array[String] = []
  for entry in [transaction.parquet, transaction.events] {
    if entry.existed {
      match remove_transaction_file(entry.backup) {
        Ok(_) => ()
        Err(message) =>
          warnings.push(
            "outputs are committed but backup cleanup failed for \{entry.backup}: \{message}",
          )
      }
    }
  }
  if warnings.is_empty() {
    @fs.remove(transaction.manifest_path, allow_missing=false) catch {
      error =>
        warnings.push(
          "outputs are committed but the completed manifest could not be removed: \{error}",
        )
    }
  } else {
    warnings.push(
      "recovery record retained for run \{transaction.run_id}; rerun recover after the cleanup blocker is released",
    )
  }
  Ok(warnings)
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
async fn locate_transaction_manifest(run_id : String) -> Result[String, String] {
  let canonical = match transaction_manifest_path_for_run(run_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let canonical_exists = @fs.exists(canonical) catch { _ => false }
  if canonical_exists {
    return Ok(canonical)
  }
  let directory = @path.Path(canonical).dirname().to_string()
  let raw_legacy = @path.Path(directory)
    .join(@path.Path("moonlineage-adapter-\{run_id}.txn.json"))
    .to_string()
  let legacy_exists = @fs.exists(raw_legacy) catch { _ => false }
  if transaction_lock_casefold(raw_legacy) !=
    transaction_lock_casefold(canonical) &&
    legacy_exists {
    return Ok(raw_legacy)
  }
  let expected = transaction_lock_casefold(
    "moonlineage-adapter-\{transaction_run_id_key(run_id)}.txn.json",
  )
  let entries = @fs.opendir(directory) catch { _ => return Ok(canonical) }
  defer entries.close()
  while true {
    match entries.next(include_hidden=true) {
      Some(entry) =>
        if transaction_lock_casefold(entry.name) == expected {
          return Ok(
            @path.Path(directory).join(@path.Path(entry.name)).to_string(),
          )
        }
      None => break
    }
  }
  Ok(canonical)
}

///|
fn parse_transaction_manifest_text(
  text : String,
) -> Result[AdapterTransaction, String] {
  match @moonlineage.validate_json_nesting(text) {
    Ok(_) => ()
    Err(message) => return Err("invalid transaction manifest: \{message}")
  }
  let value = @json.parse(text, reject_duplicate_keys=true) catch {
    error => return Err("invalid transaction manifest: \{error}")
  }
  match decode_adapter_transaction(value) {
    Ok(transaction) => Ok(transaction)
    Err(message) => Err("invalid transaction manifest: \{message}")
  }
}

///|
async fn recover_adapter_transaction(run_id : String) -> Result[String, String] {
  let manifest_path = match locate_transaction_manifest(run_id) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let text = match read_transaction_manifest_text(run_id, manifest_path) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  let transaction = match parse_transaction_manifest_text(text) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if transaction_run_id_key(transaction.run_id) !=
    transaction_run_id_key(run_id) {
    return Err("transaction manifest run id does not match the requested run")
  }
  let initial = {
    run_id: transaction.run_id,
    manifest_path,
    parquet: transaction.parquet,
    events: transaction.events,
    published: transaction.published,
  }
  let output_locks = match
    acquire_adapter_output_locks(initial.parquet.output, initial.events.output) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  defer close_adapter_output_locks(output_locks)
  // Re-read after acquiring output locks. A concurrent owner may have
  // committed, switched the manifest to published, or removed it while this
  // recovery was waiting; acting on the pre-lock snapshot could delete a
  // freshly committed output pair.
  let fresh_text = match read_transaction_manifest_text(run_id, manifest_path) {
    Ok(value) => value
    Err(_) =>
      return Err(
        "transaction completed or changed before recovery acquired output locks; no files were modified",
      )
  }
  let fresh_transaction = match parse_transaction_manifest_text(fresh_text) {
    Ok(value) => value
    Err(message) => return Err(message)
  }
  if transaction_run_id_key(fresh_transaction.run_id) !=
    transaction_run_id_key(run_id) {
    return Err("transaction manifest run id changed while acquiring locks")
  }
  if transaction_path_key(fresh_transaction.parquet.output) !=
    transaction_path_key(initial.parquet.output) ||
    transaction_path_key(fresh_transaction.events.output) !=
    transaction_path_key(initial.events.output) {
    return Err(
      "transaction output paths changed while acquiring locks; no files were modified",
    )
  }
  let with_manifest = {
    run_id: fresh_transaction.run_id,
    manifest_path,
    parquet: fresh_transaction.parquet,
    events: fresh_transaction.events,
    published: fresh_transaction.published,
  }
  if !transaction_paths_pairwise_distinct([
      manifest_path,
      with_manifest.parquet.output,
      with_manifest.parquet.backup,
      with_manifest.parquet.stage,
      with_manifest.events.output,
      with_manifest.events.backup,
      with_manifest.events.stage,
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
        with_manifest.parquet.stage,
        with_manifest.events.output,
        with_manifest.events.backup,
        with_manifest.events.stage,
      ],
      "invalid transaction manifest: transaction paths must use distinct paths",
    ) {
    Ok(_) => ()
    Err(message) => return Err(message)
  }
  let recovery = if with_manifest.published {
    finalize_published_transaction(with_manifest)
  } else {
    rollback_adapter_transaction(with_manifest)
  }
  match recovery {
    Ok(_) => Ok(manifest_path)
    Err(message) => Err(message)
  }
}
