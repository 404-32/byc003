///|
const REPORT_DISPLAY_LIMIT : Int32 = 12

///|
const REPORT_SVG_LABEL_LIMIT : Int32 = 38

///|
const MAX_REPORT_BYTES : Int64 = 8_388_608

///|
fn html_escape(value : String) -> String {
  let safe = cli_label(value)
  let output = StringBuilder()
  for char in safe {
    match char {
      '&' => output.write("&amp;")
      '<' => output.write("&lt;")
      '>' => output.write("&gt;")
      '"' => output.write("&quot;")
      _ => output.write_char(char)
    }
  }
  output.to_string()
}

///|
fn report_svg_label(value : String) -> String {
  let output = StringBuilder()
  let mut count = 0
  let mut truncated = false
  for char in value {
    if count >= REPORT_SVG_LABEL_LIMIT {
      truncated = true
      break
    }
    output.write_char(char)
    count += 1
  }
  if truncated {
    output.write_char('…')
  }
  output.to_string()
}

///|
fn report_quoted_component(value : String) -> String {
  let output = StringBuilder()
  output.write_char('"')
  for char in value {
    match char {
      '\\' => output.write("\\\\")
      '"' => output.write("\\\"")
      _ => output.write_char(char)
    }
  }
  output.write_char('"')
  output.to_string()
}

///|
fn report_dataset_label(value : @moonlineage.DatasetId) -> String {
  "namespace=\{report_quoted_component(value.namespace_id())} · name=\{report_quoted_component(value.name())}"
}

///|
fn report_job_label(value : @moonlineage.JobId) -> String {
  "namespace=\{report_quoted_component(value.namespace_id())} · name=\{report_quoted_component(value.name())}"
}

///|
fn append_svg_box(
  output : StringBuilder,
  label : String,
  x : Int32,
  y : Int32,
  width : Int32,
  class_name : String,
) -> Unit {
  let escaped = html_escape(label)
  let visible = html_escape(report_svg_label(label))
  output.write(
    "<g class=\"node \{class_name}\"><title>\{escaped}</title><rect x=\"\{x}\" y=\"\{y}\" width=\"\{width}\" height=\"38\" rx=\"8\"/><text x=\"\{x + 14}\" y=\"\{y + 24}\">\{visible}</text></g>",
  )
}

///|
fn append_svg_edge(
  output : StringBuilder,
  from_x : Int32,
  from_y : Int32,
  to_x : Int32,
  to_y : Int32,
) -> Unit {
  let middle = (from_x + to_x) / 2
  output.write(
    "<path d=\"M\{from_x} \{from_y} C\{middle} \{from_y}, \{middle} \{to_y}, \{to_x} \{to_y}\" class=\"edge\"/>",
  )
}

///|
fn append_report_list(
  output : StringBuilder,
  title : String,
  values : Array[String],
  empty_label : String,
) -> Unit {
  output.write("<article><h3>\{title}</h3>")
  if values.is_empty() {
    output.write("<p class=\"empty\">\{empty_label}</p>")
  } else {
    output.write("<ul>")
    let visible = if values.length() < REPORT_DISPLAY_LIMIT {
      values.length()
    } else {
      REPORT_DISPLAY_LIMIT
    }
    let mut index = 0
    while index < visible {
      output.write("<li>\{html_escape(values[index])}</li>")
      index += 1
    }
    output.write("</ul>")
    if values.length() > visible {
      output.write(
        "<p class=\"more\">+\{values.length() - visible} more entries in the machine-readable JSON report</p>",
      )
    }
  }
  output.write("</article>")
}

///|
fn dataset_labels(values : Array[@moonlineage.DatasetId]) -> Array[String] {
  let labels = []
  for value in values {
    labels.push(report_dataset_label(value))
  }
  labels
}

///|
fn job_labels(values : Array[@moonlineage.JobId]) -> Array[String] {
  let labels = []
  for value in values {
    labels.push(report_job_label(value))
  }
  labels
}

///|
fn estimated_report_label_bytes(value : String, occurrences : Int64) -> Int64 {
  // Each UTF-16 code unit expands to at most eight ASCII bytes after
  // cli_label + html_escape (for example, a control character becomes
  // "\\u{xxxx}"). Full upstream dataset labels appear once in the SVG tooltip
  // and once in the HTML list. Downstream datasets appear once in the SVG
  // tooltip, while job labels appear once in their HTML list.
  value.length().to_int64() * 8L * occurrences
}

///|
fn estimated_report_bytes(
  source_label : String,
  target_label : String,
  upstream_datasets : Array[@moonlineage.DatasetId],
  upstream_jobs : Array[@moonlineage.JobId],
  downstream_datasets : Array[@moonlineage.DatasetId],
  downstream_jobs : Array[@moonlineage.JobId],
) -> Int64 {
  let mut total = 65_536L +
    estimated_report_label_bytes(source_label, 1L) +
    estimated_report_label_bytes(target_label, 3L)
  let mut index = 0
  while index < upstream_datasets.length() && index < REPORT_DISPLAY_LIMIT {
    total += estimated_report_label_bytes(
      report_dataset_label(upstream_datasets[index]),
      2L,
    )
    index += 1
  }
  index = 0
  while index < downstream_datasets.length() && index < REPORT_DISPLAY_LIMIT {
    total += estimated_report_label_bytes(
      report_dataset_label(downstream_datasets[index]),
      1L,
    )
    index += 1
  }
  index = 0
  while index < upstream_jobs.length() && index < REPORT_DISPLAY_LIMIT {
    total += estimated_report_label_bytes(
      report_job_label(upstream_jobs[index]),
      1L,
    )
    index += 1
  }
  index = 0
  while index < downstream_jobs.length() && index < REPORT_DISPLAY_LIMIT {
    total += estimated_report_label_bytes(
      report_job_label(downstream_jobs[index]),
      1L,
    )
    index += 1
  }
  total
}

///|
fn render_lineage_report_html(
  graph : @moonlineage.LineageGraph,
  source_path : String,
  target : @moonlineage.DatasetId,
  upstream_datasets : Array[@moonlineage.DatasetId],
  upstream_jobs : Array[@moonlineage.JobId],
  downstream_datasets : Array[@moonlineage.DatasetId],
  downstream_jobs : Array[@moonlineage.JobId],
) -> String {
  let upstream_display = if upstream_datasets.length() < REPORT_DISPLAY_LIMIT {
    upstream_datasets.length()
  } else {
    REPORT_DISPLAY_LIMIT
  }
  let downstream_display = if downstream_datasets.length() <
    REPORT_DISPLAY_LIMIT {
    downstream_datasets.length()
  } else {
    REPORT_DISPLAY_LIMIT
  }
  let max_rows = if upstream_display > downstream_display {
    upstream_display
  } else {
    downstream_display
  }
  let rows = if max_rows < 1 { 1 } else { max_rows }
  let height = 92 + rows * 50
  let focus_y = 42 + (rows - 1) * 50 / 2
  let target_label = report_dataset_label(target)
  let output = StringBuilder()
  output.write(
    "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'\"><title>MoonLineage report · \{html_escape(target_label)}</title>",
  )
  output.write(
    "<style>:root{color-scheme:light dark;--bg:#f8fafc;--panel:#ffffff;--text:#0f172a;--muted:#64748b;--line:#cbd5e1;--accent:#4f46e5;--down:#ea580c;--up:#059669}@media(prefers-color-scheme:dark){:root{--bg:#0f172a;--panel:#1e293b;--text:#e2e8f0;--muted:#94a3b8;--line:#334155;--accent:#818cf8;--down:#fb923c;--up:#34d399}}*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--text);font:15px/1.55 system-ui,sans-serif}main{max-width:1180px;margin:auto;padding:28px}.hero,.panel,.metric{background:var(--panel);border:1px solid var(--line);border-radius:14px}.hero{padding:24px 28px;margin-bottom:16px}.eyebrow{color:var(--accent);font-weight:700;text-transform:uppercase;letter-spacing:.08em;font-size:12px}h1{margin:.25rem 0 .5rem;font-size:2rem}h2{margin:0 0 14px;font-size:1.1rem}.lead{color:var(--muted);margin:0}.metrics{display:grid;grid-template-columns:repeat(4,1fr);gap:12px;margin-bottom:16px}.metric{padding:16px}.metric strong{display:block;font-size:1.6rem}.metric span{color:var(--muted);font-size:13px}.panel{padding:20px;margin-bottom:16px}.grid{display:grid;grid-template-columns:repeat(3,1fr);gap:14px}.grid article{border:1px solid var(--line);border-radius:10px;padding:14px}.grid h3{margin:0 0 8px;font-size:14px}.grid ul{margin:0;padding-left:18px}.empty,.more{color:var(--muted);font-size:13px}.graph{width:100%;height:auto}.node rect{fill:var(--panel);stroke:var(--line)}.node text{fill:var(--text);font:13px system-ui,sans-serif}.focus rect{stroke:var(--accent);stroke-width:2}.upstream rect{stroke:var(--up);stroke-width:1.5}.downstream rect{stroke:var(--down);stroke-width:1.5}.edge{fill:none;stroke:var(--muted);stroke-width:1.5;stroke-dasharray:5 4}.foot{color:var(--muted);font-size:12px}.focus-card{border-left:4px solid var(--accent);padding-left:14px}@media(max-width:800px){.metrics,.grid{grid-template-columns:1fr 1fr}}@media(max-width:560px){main{padding:14px}.metrics,.grid{grid-template-columns:1fr}}</style></head><body><main>",
  )
  output.write(
    "<section class=\"hero\"><div class=\"eyebrow\">MoonLineage · MoonBit impact report</div><h1>\{html_escape(target_label)}</h1><p class=\"lead\">Source: \{html_escape(source_path)} · Offline self-contained report generated from OpenLineage events.</p></section>",
  )
  output.write(
    "<section class=\"metrics\"><div class=\"metric\"><strong>\{downstream_datasets.length()}</strong><span>downstream datasets</span></div><div class=\"metric\"><strong>\{downstream_jobs.length()}</strong><span>affected jobs</span></div><div class=\"metric\"><strong>\{upstream_datasets.length()}</strong><span>upstream datasets</span></div><div class=\"metric\"><strong>\{graph.loaded_event_count()}</strong><span>unique events</span></div></section>",
  )
  output.write("<section class=\"panel\"><h2>Transitive lineage</h2>")
  output.write(
    "<svg class=\"graph\" viewBox=\"0 0 1020 \{height}\" role=\"img\" aria-label=\"Upstream, focus, and downstream lineage\">",
  )
  output.write(
    "<text x=\"20\" y=\"24\" class=\"foot\">UPSTREAM DATASETS</text><text x=\"360\" y=\"24\" class=\"foot\">FOCUS</text><text x=\"710\" y=\"24\" class=\"foot\">DOWNSTREAM DATASETS</text>",
  )
  let mut index = 0
  while index < upstream_display {
    let y = 42 + index * 50
    let label = report_dataset_label(upstream_datasets[index])
    append_svg_box(output, label, 20, y, 290, "upstream")
    append_svg_edge(output, 310, y + 19, 352, focus_y + 19)
    index += 1
  }
  append_svg_box(output, target_label, 360, focus_y, 300, "focus")
  index = 0
  while index < downstream_display {
    let y = 42 + index * 50
    let label = report_dataset_label(downstream_datasets[index])
    append_svg_box(output, label, 710, y, 290, "downstream")
    append_svg_edge(output, 668, focus_y + 19, 710, y + 19)
    index += 1
  }
  if upstream_datasets.length() > upstream_display {
    output.write(
      "<text x=\"20\" y=\"\{height - 8}\" class=\"foot\">+\{upstream_datasets.length() - upstream_display} more upstream datasets</text>",
    )
  }
  if downstream_datasets.length() > downstream_display {
    output.write(
      "<text x=\"710\" y=\"\{height - 8}\" class=\"foot\">+\{downstream_datasets.length() - downstream_display} more downstream datasets</text>",
    )
  }
  output.write("</svg></section>")
  output.write("<section class=\"grid\">")
  append_report_list(
    output,
    "Upstream datasets",
    dataset_labels(upstream_datasets),
    "No upstream datasets.",
  )
  append_report_list(
    output,
    "Upstream jobs",
    job_labels(upstream_jobs),
    "No upstream jobs.",
  )
  append_report_list(
    output,
    "Affected downstream jobs",
    job_labels(downstream_jobs),
    "No downstream jobs.",
  )
  output.write("</section>")
  output.write(
    "<section class=\"panel focus-card\"><h2>Next steps</h2><p>Use <code>snapshot</code> to persist this graph, <code>snapshot-update</code> to merge another batch, and <code>schema-check</code> in CI to block breaking field changes.</p><p class=\"foot\">Graph: \{graph.event_count()} run events · \{graph.job_count()} jobs · \{graph.dataset_count()} datasets. Generated by MoonBit without external network or browser dependencies.</p></section>",
  )
  output.write("</main></body></html>")
  output.to_string()
}

///|
async fn report_file(
  input_path : String,
  output_path : String,
  namespace_id : String,
  dataset_name : String,
  from_snapshot : Bool,
) -> Unit {
  if aliases_existing_file(input_path, output_path) {
    raise Failure::Failure(
      "input events and HTML report paths must be distinct",
    )
  }
  let graph = load_query_graph(input_path, from_snapshot)
  let target = @moonlineage.DatasetId::new(namespace_id, dataset_name)
  if !graph.contains_dataset(target) {
    raise Failure::Failure(
      "dataset not found: \{cli_label(target.qualified_name())}",
    )
  }
  let upstream_datasets = graph.upstream_datasets(target)
  let downstream_datasets = graph.downstream_datasets(target)
  let upstream_jobs = graph.upstream_jobs(target)
  let downstream_jobs = graph.impacted_jobs(target)
  let source_label = @path.Path(input_path).basename().to_owned()
  let target_label = report_dataset_label(target)
  let estimated_bytes = estimated_report_bytes(
    source_label, target_label, upstream_datasets, upstream_jobs, downstream_datasets,
    downstream_jobs,
  )
  if estimated_bytes > MAX_REPORT_BYTES {
    raise Failure::Failure(
      "HTML report exceeds the 8388608-byte limit (estimated upper bound: \{estimated_bytes} bytes)",
    )
  }
  let html = render_lineage_report_html(
    graph, source_label, target, upstream_datasets, upstream_jobs, downstream_datasets,
    downstream_jobs,
  )
  let report_bytes = utf8_byte_length(html)
  if report_bytes > MAX_REPORT_BYTES {
    raise Failure::Failure(
      "HTML report exceeds the 8388608-byte limit (actual: \{report_bytes} bytes)",
    )
  }
  write_text_atomic(output_path, html)
  println(
    "report: \{downstream_datasets.length()} downstream datasets, \{downstream_jobs.length()} affected jobs",
  )
}
