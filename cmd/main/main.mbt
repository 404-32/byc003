///|
const MAX_INPUT_BYTES : Int64 = 67_108_864

///|
const MAX_EVENT_LINE_BYTES : Int32 = 1_048_576

///|
const MAX_INPUT_EVENTS : Int32 = 10_000

///|
async fn read_bounded_text(path : String) -> String {
  let size = @fs.file_size(path) catch {
    error => raise Failure::Failure("cannot inspect \{path}: \{error}")
  }
  if size > MAX_INPUT_BYTES {
    raise Failure::Failure(
      "\{path}: input exceeds the 67108864-byte limit (actual: \{size} bytes)",
    )
  }
  @fs.read_text(path)
}

///|
fn atomic_temp_path(path : String) -> String {
  let mut suffix = @env.now().to_string()
  match @env.rand(8) {
    Some(bytes) =>
      for byte in bytes {
        suffix = suffix + byte.to_hex()
      }
    None => ()
  }
  "\{path}.tmp.\{suffix}"
}

///|
async fn write_text_atomic(path : String, text : String) -> Unit {
  let temporary = atomic_temp_path(path)
  errdefer (@fs.remove(temporary, allow_missing=true) catch { _ => () })
  @fs.write_text(temporary, text, sync=@fs.Full)
  @fs.rename(temporary, path, replace=true)
}

///|
fn print_dataset_list(
  title : String,
  values : Array[@moonlineage.DatasetId],
) -> Unit {
  println("\{title}: \{values.length()}")
  for value in values {
    println("  - \{value.qualified_name()}")
  }
}

///|
fn print_job_list(title : String, values : Array[@moonlineage.JobId]) -> Unit {
  println("\{title}: \{values.length()}")
  for value in values {
    println("  - \{value.qualified_name()}")
  }
}

///|
fn demo() -> Unit {
  let graph = @moonlineage.LineageGraph::new()
  let raw = @moonlineage.DatasetId::new("s3", "raw/orders")
  let curated = @moonlineage.DatasetId::new("s3", "curated/orders")
  let features = @moonlineage.DatasetId::new("warehouse", "ml/orders_features")
  let model = @moonlineage.DatasetId::new("ml", "fraud-model-v3")
  let clean = @moonlineage.LineageEvent::new(
    "2026-12-03T08:00:00Z",
    "https://github.com/404-32/byc003",
    @moonlineage.Complete,
    "11111111-1111-4111-8111-111111111111",
    @moonlineage.JobId::new("orders", "clean"),
    [@moonlineage.DatasetRef::new(raw)],
    [@moonlineage.DatasetRef::new(curated)],
  )
  let build_features = @moonlineage.LineageEvent::new(
    "2026-12-03T08:10:00Z",
    "https://github.com/404-32/byc003",
    @moonlineage.Complete,
    "22222222-2222-4222-8222-222222222222",
    @moonlineage.JobId::new("ml", "build_features"),
    [@moonlineage.DatasetRef::new(curated)],
    [@moonlineage.DatasetRef::new(features)],
  )
  let train = @moonlineage.LineageEvent::new(
    "2026-12-03T08:20:00Z",
    "https://github.com/404-32/byc003",
    @moonlineage.Complete,
    "33333333-3333-4333-8333-333333333333",
    @moonlineage.JobId::new("ml", "train"),
    [@moonlineage.DatasetRef::new(features)],
    [@moonlineage.DatasetRef::new(model)],
  )
  ignore(graph.ingest([clean, build_features, train]))
  println("MoonLineage demo")
  println(
    "Graph: \{graph.event_count()} events, \{graph.job_count()} jobs, \{graph.dataset_count()} datasets",
  )
  print_dataset_list("Downstream impact", graph.downstream_datasets(raw))
  print_job_list("Affected jobs", graph.impacted_jobs(raw))
}

///|
fn usage() -> Unit {
  println("MoonLineage")
  println("  moon run cmd/main")
  println("  moon run cmd/main -- validate <events.ndjson>")
  println("  moon run cmd/main -- roundtrip <input.ndjson> <output.ndjson>")
  println("  moon run cmd/main -- impact <events.ndjson> <namespace> <dataset>")
  println(
    "  moon run cmd/main -- upstream <events.ndjson> <namespace> <dataset>",
  )
  println("  moon run cmd/main -- status <events.ndjson> <namespace> <job>")
  println("  moon run cmd/main -- snapshot <events.ndjson> <snapshot.json>")
  println("  moon run cmd/main -- replay <snapshot.json>")
  println("  moon run cmd/main -- schema-check <before.json> <after.json>")
  println("  moon run cmd/main -- column-lineage <query.sql>")
  println("")
  println("Input is one OpenLineage RunEvent JSON object per line.")
}

///|
async fn load_events(path : String) -> Array[@moonlineage.OpenLineageEvent] {
  let text = read_bounded_text(path)
  match @moonlineage.decode_openlineage_event_text(text) {
    Ok(event) => {
      if text.length() > MAX_EVENT_LINE_BYTES {
        raise Failure::Failure(
          "\{path}: OpenLineage event exceeds the 1048576-byte line limit",
        )
      }
      return [event]
    }
    Err(_) => ()
  }
  let events = []
  let mut line_number = 0
  let mut event_count = 0
  for part in text.split("\n") {
    line_number += 1
    let line = part.trim()
    if !line.is_empty() {
      if line.length() > MAX_EVENT_LINE_BYTES {
        raise Failure::Failure(
          "line \{line_number}: exceeds the 1048576-byte line limit",
        )
      }
      event_count += 1
      if event_count > MAX_INPUT_EVENTS {
        raise Failure::Failure(
          "input exceeds the 10000-event limit at line \{line_number}",
        )
      }
      match @moonlineage.decode_openlineage_event_text(line) {
        Ok(event) => events.push(event)
        Err(message) =>
          raise Failure::Failure("line \{line_number}: \{message}")
      }
    }
  }
  if events.is_empty() {
    raise Failure::Failure("input contains no OpenLineage events")
  }
  events
}

///|
async fn load_graph(path : String) -> @moonlineage.LineageGraph {
  let graph = @moonlineage.LineageGraph::new()
  for event in load_events(path) {
    graph.apply_openlineage_event(event)
  }
  graph
}

///|
async fn roundtrip_file(input_path : String, output_path : String) -> Unit {
  let events = load_events(input_path)
  let mut output = ""
  for event in events {
    output = output + @moonlineage.encode_openlineage_event_text(event) + "\n"
  }
  write_text_atomic(output_path, output)
  println("roundtrip: \{events.length()} OpenLineage events")
}

///|
async fn load_snapshot(path : String) -> @moonlineage.LineageGraph {
  let text = read_bounded_text(path)
  match @moonlineage.replay_snapshot_json_text(text) {
    Ok(graph) => graph
    Err(message) => raise Failure::Failure(message)
  }
}

///|
struct SchemaInput {
  fields : Array[@moonlineage.SchemaField]
  dataset : @moonlineage.DatasetId?
}

///|
async fn load_schema(path : String) -> SchemaInput {
  let text = read_bounded_text(path)
  let value = @json.parse(text, reject_duplicate_keys=true) catch {
    error => raise Failure::Failure("invalid schema JSON: \{error.to_string()}")
  }
  let fields = match @moonlineage.decode_schema_text(text) {
    Ok(fields) => fields
    Err(message) => raise Failure::Failure(message)
  }
  let dataset = match value {
    Object(object) =>
      if object.contains("namespace") && object.contains("name") {
        let decoded = match @moonlineage.decode_dataset(value, "$") {
          Ok(value) => value
          Err(message) => raise Failure::Failure(message)
        }
        Some(decoded.id)
      } else {
        None
      }
    _ => None
  }
  { fields, dataset, }
}

///|
async fn snapshot_file(input_path : String, output_path : String) -> Unit {
  let graph = load_graph(input_path)
  write_text_atomic(output_path, graph.snapshot_json_text())
  println("snapshot: \{graph.loaded_event_count()} OpenLineage events")
}

///|
async fn main {
  let args = @env.args()
  if args.length() <= 1 {
    demo()
    return
  }
  match args[1] {
    "demo" => demo()
    "help" | "--help" | "-h" => usage()
    "validate" =>
      if args.length() == 3 {
        let graph = load_graph(args[2]) catch {
          error => {
            eprintln("validation failed: \{error}")
            @env.exit(2)
          }
        }
        println(
          "valid: \{graph.loaded_event_count()} events, \{graph.event_count()} run events, \{graph.job_count()} jobs, \{graph.dataset_count()} datasets",
        )
      } else {
        usage()
        @env.exit(2)
      }
    "roundtrip" =>
      if args.length() == 4 {
        roundtrip_file(args[2], args[3]) catch {
          error => {
            eprintln("roundtrip failed: \{error}")
            @env.exit(2)
          }
        }
      } else {
        usage()
        @env.exit(2)
      }
    "impact" =>
      if args.length() == 5 {
        let graph = load_graph(args[2]) catch {
          error => {
            eprintln("lineage load failed: \{error}")
            @env.exit(2)
          }
        }
        let target = @moonlineage.DatasetId::new(args[3], args[4])
        print_dataset_list(
          "Downstream impact",
          graph.downstream_datasets(target),
        )
        print_job_list("Affected jobs", graph.impacted_jobs(target))
      } else {
        usage()
        @env.exit(2)
      }
    "upstream" =>
      if args.length() == 5 {
        let graph = load_graph(args[2]) catch {
          error => {
            eprintln("lineage load failed: \{error}")
            @env.exit(2)
          }
        }
        let target = @moonlineage.DatasetId::new(args[3], args[4])
        print_dataset_list("Upstream datasets", graph.upstream_datasets(target))
        print_job_list("Upstream jobs", graph.upstream_jobs(target))
      } else {
        usage()
        @env.exit(2)
      }
    "status" =>
      if args.length() == 5 {
        let graph = load_graph(args[2]) catch {
          error => {
            eprintln("lineage load failed: \{error}")
            @env.exit(2)
          }
        }
        let job = @moonlineage.JobId::new(args[3], args[4])
        match graph.job_status(job) {
          None => {
            eprintln("job not found: \{job.qualified_name()}")
            @env.exit(2)
          }
          Some(status) => {
            println("Job: \{status.job.qualified_name()}")
            println("Lifecycle: \{status.lifecycle_state.label()}")
            println("Active runs: \{status.active_runs}")
            match (status.current_run_id, status.latest_event_type) {
              (Some(run_id), Some(event_type)) => {
                println("Current run: \{run_id}")
                println("Latest event: \{event_type.event_type()}")
                println(
                  "Latest event time: \{status.latest_event_time.unwrap()}",
                )
              }
              _ => println("Current run: none")
            }
          }
        }
      } else {
        usage()
        @env.exit(2)
      }
    "snapshot" =>
      if args.length() == 4 {
        snapshot_file(args[2], args[3]) catch {
          error => {
            eprintln("snapshot failed: \{error}")
            @env.exit(2)
          }
        }
      } else {
        usage()
        @env.exit(2)
      }
    "replay" =>
      if args.length() == 3 {
        let graph = load_snapshot(args[2]) catch {
          error => {
            eprintln("snapshot replay failed: \{error}")
            @env.exit(2)
          }
        }
        println(
          "replayed: \{graph.loaded_event_count()} events, \{graph.job_count()} jobs, \{graph.dataset_count()} datasets",
        )
      } else {
        usage()
        @env.exit(2)
      }
    "schema-check" =>
      if args.length() == 4 {
        let before = load_schema(args[2]) catch {
          error => {
            eprintln("before schema failed: \{error}")
            @env.exit(2)
          }
        }
        let after = load_schema(args[3]) catch {
          error => {
            eprintln("after schema failed: \{error}")
            @env.exit(2)
          }
        }
        match (before.dataset, after.dataset) {
          (Some(before_dataset), Some(after_dataset)) =>
            if before_dataset != after_dataset {
              eprintln(
                "schema datasets differ: \{before_dataset.qualified_name()} != \{after_dataset.qualified_name()}",
              )
              @env.exit(2)
            }
          _ => ()
        }
        let report = @moonlineage.schema_compatibility_report(
          before.fields,
          after.fields,
        )
        println(report.to_json().stringify(indent=2))
        if !report.compatible() {
          @env.exit(3)
        }
      } else {
        usage()
        @env.exit(2)
      }
    "column-lineage" =>
      if args.length() == 3 {
        let sql = read_bounded_text(args[2]) catch {
          error => {
            eprintln("column lineage failed: \{error}")
            @env.exit(2)
          }
        }
        let report = match @moonlineage.parse_column_lineage_sql(sql) {
          Ok(value) => value
          Err(message) => {
            eprintln("column lineage failed: \{message}")
            @env.exit(2)
          }
        }
        println(report.to_json().stringify(indent=2))
      } else {
        usage()
        @env.exit(2)
      }
    _ => {
      usage()
      @env.exit(2)
    }
  }
}
