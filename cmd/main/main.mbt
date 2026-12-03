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
    "run-clean-001",
    @moonlineage.JobId::new("orders", "clean"),
    [@moonlineage.DatasetRef::new(raw)],
    [@moonlineage.DatasetRef::new(curated)],
  )
  let build_features = @moonlineage.LineageEvent::new(
    "2026-12-03T08:10:00Z",
    "https://github.com/404-32/byc003",
    @moonlineage.Complete,
    "run-feature-001",
    @moonlineage.JobId::new("ml", "build_features"),
    [@moonlineage.DatasetRef::new(curated)],
    [@moonlineage.DatasetRef::new(features)],
  )
  let train = @moonlineage.LineageEvent::new(
    "2026-12-03T08:20:00Z",
    "https://github.com/404-32/byc003",
    @moonlineage.Complete,
    "run-train-001",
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
  println("  moon run cmd/main -- impact <events.ndjson> <namespace> <dataset>")
  println("")
  println("Input is one OpenLineage RunEvent JSON object per line.")
}

///|
async fn load_graph(path : String) -> @moonlineage.LineageGraph {
  let text = @fs.read_text(path)
  let graph = @moonlineage.LineageGraph::new()
  let mut line_number = 0
  for part in text.split("\n") {
    line_number += 1
    let line = part.trim()
    if !line.is_empty() {
      match @moonlineage.decode_run_event_text(line) {
        Ok(event) => ignore(graph.apply(event))
        Err(message) =>
          raise Failure::Failure("line \{line_number}: \{message}")
      }
    }
  }
  graph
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
    "validate" =>
      if args.length() == 3 {
        let graph = load_graph(args[2]) catch {
          error => {
            println("validation failed: \{error}")
            return
          }
        }
        println(
          "valid: \{graph.event_count()} events, \{graph.job_count()} jobs, \{graph.dataset_count()} datasets",
        )
      } else {
        usage()
      }
    "impact" =>
      if args.length() == 5 {
        let graph = load_graph(args[2]) catch {
          error => {
            println("lineage load failed: \{error}")
            return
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
      }
    _ => usage()
  }
}
