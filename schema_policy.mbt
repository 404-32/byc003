///|
pub const SCHEMA_COMPATIBILITY_REPORT_SCHEMA = "moonlineage.schema-compatibility.v1"

///|
#derive(Eq, @debug.Debug)
pub(all) enum ChangeSeverity {
  Compatible
  Warning
  Breaking
}

///|
pub fn ChangeSeverity::label(self : ChangeSeverity) -> String {
  match self {
    Compatible => "compatible"
    Warning => "warning"
    Breaking => "breaking"
  }
}

///|
#derive(Eq, @debug.Debug)
pub struct SchemaCompatibilityReport {
  severity : ChangeSeverity
  changes : Array[SchemaChange]
}

///|
pub fn SchemaCompatibilityReport::compatible(
  self : SchemaCompatibilityReport,
) -> Bool {
  self.severity != Breaking
}

///|
pub fn classify_schema_change(change : SchemaChange) -> ChangeSeverity {
  match change {
    Added(_, _) => Compatible
    Removed(_, _) | TypeChanged(_, _, _) => Breaking
    NullabilityChanged(_, before, after) =>
      if before && !after {
        Breaking
      } else if !before && after {
        Warning
      } else {
        Compatible
      }
  }
}

///|
pub fn schema_compatibility_report(
  before : Array[SchemaField],
  after : Array[SchemaField],
) -> SchemaCompatibilityReport {
  let changes = diff_schema(before, after)
  let mut severity = Compatible
  for change in changes {
    let change_severity = classify_schema_change(change)
    if change_severity == Breaking {
      severity = Breaking
    } else if change_severity == Warning && severity == Compatible {
      severity = Warning
    }
  }
  { severity, changes, }
}

///|
fn decode_schema_facet_with_optional_metadata(
  facet : Map[String, Json],
  path : String,
) -> Result[Array[SchemaField], String] {
  if facet.contains("_producer") {
    match validate_uri(facet, "_producer", path) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
  }
  if facet.contains("_schemaURL") {
    let schema_url = match validate_uri(facet, "_schemaURL", path) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    if schema_url != SCHEMA_DATASET_FACET_SCHEMA_URL {
      return Err("\{path}._schemaURL: unsupported SchemaDatasetFacet version")
    }
  }
  match facet.get("_deleted") {
    None | Some(False) => decode_schema_fields(facet, path)
    Some(True) => Err("\{path}: deleted schema facet has no active schema")
    Some(_) => Err("\{path}._deleted: expected boolean")
  }
}

///|
/// Accepts a complete OpenLineage dataset, a bare schema facet
/// (`{"fields": [...]}`), an object containing `facets.schema`, or a fields
/// array. All forms use the same field decoder as RunEvent ingestion.
pub fn decode_schema_text(
  input : StringView,
) -> Result[Array[SchemaField], String] {
  match validate_json_nesting(input) {
    Ok(_) => ()
    Err(message) => return Err("invalid schema JSON: \{message}")
  }
  let value = @json.parse(
    input,
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  ) catch {
    error => return Err("invalid schema JSON: \{error.to_string()}")
  }
  decode_schema_json(value)
}

///|
/// Decodes an already parsed OpenLineage dataset or schema JSON value using
/// the same validation policy as `decode_schema_text`.
pub fn decode_schema_json(value : Json) -> Result[Array[SchemaField], String] {
  match validate_json_value_nesting_limit(value, MAX_JSON_NESTING_DEPTH) {
    Ok(_) => ()
    Err(message) => return Err("$: \{message}")
  }
  match value {
    Object(object) => {
      if object.contains("namespace") && object.contains("name") {
        let facets = match object.get("facets") {
          Some(Object(value)) => value
          Some(_) => return Err("$.facets: expected object")
          None => return Err("$.facets.schema: missing required field")
        }
        if !facets.contains("schema") {
          return Err("$.facets.schema: missing required field")
        }
        let dataset = match decode_dataset(value, "$") {
          Ok(value) => value
          Err(message) => return Err(message)
        }
        if dataset.facets.get("schema") is Some(Object(schema_facet)) &&
          schema_facet.get("_deleted") is Some(True) {
          return Err(
            "$.facets.schema: deleted schema facet has no active schema",
          )
        }
        return Ok(dataset.schema)
      }
      if object.contains("fields") {
        return decode_schema_facet_with_optional_metadata(object, "$")
      }
      let facets = match object.get("facets") {
        Some(Object(value)) => value
        Some(_) => return Err("$.facets: expected object")
        None => return Err("$: expected fields or facets.schema.fields")
      }
      let schema = match facets.get("schema") {
        Some(Object(value)) => value
        Some(_) => return Err("$.facets.schema: expected object")
        None => return Err("$.facets.schema: missing required field")
      }
      decode_schema_facet_with_optional_metadata(schema, "$.facets.schema")
    }
    Array(values) => {
      let container = Map([])
      container.set("fields", Json::array(values))
      decode_schema_fields(container, "$")
    }
    _ => Err("$: expected schema object or fields array")
  }
}

///|
fn schema_change_json(change : SchemaChange) -> Json {
  match change {
    Added(name, data_type) =>
      Json::object({
        "kind": Json::string("added"),
        "severity": Json::string("compatible"),
        "field": Json::string(name),
        "after_type": Json::string(data_type),
      })
    Removed(name, data_type) =>
      Json::object({
        "kind": Json::string("removed"),
        "severity": Json::string("breaking"),
        "field": Json::string(name),
        "before_type": Json::string(data_type),
      })
    TypeChanged(name, before, after) =>
      Json::object({
        "kind": Json::string("type_changed"),
        "severity": Json::string("breaking"),
        "field": Json::string(name),
        "before_type": Json::string(before),
        "after_type": Json::string(after),
      })
    NullabilityChanged(name, before, after) =>
      Json::object({
        "kind": Json::string("nullability_changed"),
        "severity": Json::string(
          classify_schema_change(NullabilityChanged(name, before, after)).label(),
        ),
        "field": Json::string(name),
        "before_nullable": Json::boolean(before),
        "after_nullable": Json::boolean(after),
      })
  }
}

///|
pub fn SchemaCompatibilityReport::to_json(
  self : SchemaCompatibilityReport,
) -> Json {
  let changes = []
  for change in self.changes {
    changes.push(schema_change_json(change))
  }
  Json::object({
    "schema": Json::string(SCHEMA_COMPATIBILITY_REPORT_SCHEMA),
    "compatible": Json::boolean(self.compatible()),
    "severity": Json::string(self.severity.label()),
    "changes": Json::array(changes),
  })
}
