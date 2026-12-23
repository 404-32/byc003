///|
fn expect_object(
  value : Json,
  path : String,
) -> Result[Map[String, Json], String] {
  match value {
    Object(value) => Ok(value)
    _ => Err("\{path}: expected JSON object")
  }
}

///|
fn required(
  object : Map[String, Json],
  key : String,
  path : String,
) -> Result[Json, String] {
  match object.get(key) {
    Some(value) => Ok(value)
    None => Err("\{path}.\{key}: missing required field")
  }
}

///|
fn required_string(
  object : Map[String, Json],
  key : String,
  path : String,
) -> Result[String, String] {
  match required(object, key, path) {
    Err(message) => Err(message)
    Ok(value) =>
      match value {
        String(value) =>
          if value.is_empty() {
            Err("\{path}.\{key}: must not be empty")
          } else {
            Ok(value)
          }
        _ => Err("\{path}.\{key}: expected string")
      }
  }
}

///|
fn optional_array(
  object : Map[String, Json],
  key : String,
  path : String,
) -> Result[Array[Json], String] {
  match object.get(key) {
    None => Ok([])
    Some(Array(values)) => Ok(values)
    Some(_) => Err("\{path}.\{key}: expected array")
  }
}

///|
fn optional_object_map(
  object : Map[String, Json],
  key : String,
  path : String,
) -> Result[Map[String, Json], String] {
  match object.get(key) {
    None => Ok(Map([]))
    Some(value) => expect_object(value, "\{path}.\{key}")
  }
}

///|
priv enum JsonCloneTarget {
  ArrayTarget(Array[Json])
  ObjectTarget(Map[String, Json], String)
}

///|
priv enum JsonCloneTask {
  Visit(Json, JsonCloneTarget)
}

///|
fn json_clone_put(target : JsonCloneTarget, value : Json) -> Unit {
  match target {
    ArrayTarget(values) => values.push(value)
    ObjectTarget(values, key) => values.set(key, value)
  }
}

///|
fn clone_json(value : Json) -> Json {
  let roots : Array[Json] = []
  let tasks : Array[JsonCloneTask] = [Visit(value, ArrayTarget(roots))]
  while !tasks.is_empty() {
    match tasks.unsafe_pop() {
      Visit(current, target) =>
        match current {
          Null => json_clone_put(target, Json::null())
          True => json_clone_put(target, Json::boolean(true))
          False => json_clone_put(target, Json::boolean(false))
          Number(number, repr~) =>
            json_clone_put(
              target,
              match repr {
                Some(value) => Json::number(number, repr=value)
                None => Json::number(number)
              },
            )
          String(value) => json_clone_put(target, Json::string(value))
          Array(values) => {
            let copied : Array[Json] = []
            json_clone_put(target, Json::array(copied))
            let mut index = values.length() - 1
            while index >= 0 {
              tasks.push(Visit(values[index], ArrayTarget(copied)))
              index -= 1
            }
          }
          Object(values) => {
            let copied : Map[String, Json] = Map([])
            json_clone_put(target, Json::object(copied))
            let keys : Array[String] = []
            let children : Array[Json] = []
            for key, child in values {
              keys.push(key)
              children.push(child)
            }
            let mut index = keys.length() - 1
            while index >= 0 {
              tasks.push(
                Visit(children[index], ObjectTarget(copied, keys[index])),
              )
              index -= 1
            }
          }
        }
    }
  }
  roots[0]
}

///|
fn clone_map(source : Map[String, Json]) -> Map[String, Json] {
  let result = Map([])
  for key, value in source {
    result.set(key, clone_json(value))
  }
  result
}

///|
fn extract_extensions(
  object : Map[String, Json],
  known : Array[String],
) -> Map[String, Json] {
  let result = Map([])
  for key, value in object {
    if !known.contains(key) {
      result.set(key, clone_json(value))
    }
  }
  result
}
