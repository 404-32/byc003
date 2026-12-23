///|
/// Computes a deterministic schema diff, including field additions, removals,
/// type changes, and nullability changes.
pub fn diff_schema(
  before : Array[SchemaField],
  after : Array[SchemaField],
) -> Array[SchemaChange] {
  let changes = []
  diff_schema_fields(before, after, "", changes)
  changes
}

///|
fn escape_schema_path_component(name : String) -> String {
  let output = StringBuilder()
  for char in name {
    if char == '\\' || char == '.' {
      output.write_char('\\')
    }
    output.write_char(char)
  }
  output.to_string()
}

///|
fn schema_path(prefix : String, name : String) -> String {
  let component = escape_schema_path_component(name)
  if prefix.is_empty() {
    component
  } else {
    "\{prefix}.\{component}"
  }
}

///|
priv enum SchemaDiffTask {
  DiffOldField(SchemaField, Map[String, SchemaField], String)
  DiffAddedFields(Array[SchemaField], Map[String, Bool], String)
}

///|
fn schema_fields_by_name(
  fields : Array[SchemaField],
) -> Map[String, SchemaField] {
  let by_name : Map[String, SchemaField] = Map([])
  for field in fields {
    by_name.set(field.name, field)
  }
  by_name
}

///|
fn schema_field_names(fields : Array[SchemaField]) -> Map[String, Bool] {
  let before_names : Map[String, Bool] = Map([])
  for field in fields {
    before_names.set(field.name, true)
  }
  before_names
}

///|
fn diff_schema_fields(
  before : Array[SchemaField],
  after : Array[SchemaField],
  prefix : String,
  changes : Array[SchemaChange],
) -> Unit {
  let tasks : Array[SchemaDiffTask] = []
  let after_by_name = schema_fields_by_name(after)
  tasks.push(DiffAddedFields(after, schema_field_names(before), prefix))
  let mut index = before.length() - 1
  while index >= 0 {
    tasks.push(DiffOldField(before[index], after_by_name, prefix))
    index -= 1
  }
  while !tasks.is_empty() {
    match tasks.unsafe_pop() {
      DiffAddedFields(new_fields, existing_names, parent_prefix) =>
        for new_field in new_fields {
          if existing_names.get(new_field.name) is None {
            changes.push(
              Added(
                schema_path(parent_prefix, new_field.name),
                new_field.data_type,
              ),
            )
          }
        }
      DiffOldField(old_field, after_by_name, parent_prefix) => {
        let path = schema_path(parent_prefix, old_field.name)
        match after_by_name.get(old_field.name) {
          Some(new_field) => {
            if old_field.data_type != new_field.data_type {
              changes.push(
                TypeChanged(path, old_field.data_type, new_field.data_type),
              )
            }
            match (old_field.nullable, new_field.nullable) {
              (Some(before), Some(after)) =>
                if before != after {
                  changes.push(NullabilityChanged(path, before, after))
                }
              _ => ()
            }
            tasks.push(
              DiffAddedFields(
                new_field.children,
                schema_field_names(old_field.children),
                path,
              ),
            )
            let child_after = schema_fields_by_name(new_field.children)
            let mut child_index = old_field.children.length() - 1
            while child_index >= 0 {
              tasks.push(
                DiffOldField(old_field.children[child_index], child_after, path),
              )
              child_index -= 1
            }
          }
          None => changes.push(Removed(path, old_field.data_type))
        }
      }
    }
  }
}
