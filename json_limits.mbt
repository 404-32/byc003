///|
pub const MAX_JSON_NESTING_DEPTH : Int32 = 256

///|
pub const MAX_SNAPSHOT_JSON_NESTING_DEPTH : Int32 = 258

///|
fn validate_json_nesting_limit(
  input : StringView,
  limit : Int32,
) -> Result[Unit, String] {
  let units = input.code_units()
  let mut index = 0
  let mut depth = 0
  let mut in_string = false
  let mut escaped = false
  while index < units.length() {
    let unit = units[index].to_int()
    if in_string {
      if escaped {
        escaped = false
      } else if unit == 92 {
        escaped = true
      } else if unit == 34 {
        in_string = false
      }
    } else if unit == 34 {
      in_string = true
    } else if unit == 123 || unit == 91 {
      depth += 1
      if depth > limit {
        return Err("JSON nesting depth exceeds the \{limit}-level limit")
      }
    } else if (unit == 125 || unit == 93) && depth > 0 {
      depth -= 1
    }
    index += 1
  }
  Ok(())
}

///|
/// Rejects excessive object/array nesting before the recursive JSON parser is
/// invoked. Strings and escaped quotes do not count toward nesting depth.
pub fn validate_json_nesting(input : StringView) -> Result[Unit, String] {
  validate_json_nesting_limit(input, MAX_JSON_NESTING_DEPTH)
}

///|
/// Snapshot envelopes add a root object and an `events` array around each
/// accepted event, so the snapshot text guard allows two extra levels.
pub fn validate_snapshot_json_nesting(
  input : StringView,
) -> Result[Unit, String] {
  validate_json_nesting_limit(input, MAX_SNAPSHOT_JSON_NESTING_DEPTH)
}

///|
/// RFC 8259 number grammar for preserved numeric representations supplied by
/// programmatic `Json::number(..., repr=...)` callers.
fn validate_json_number_repr(raw : String) -> Result[Unit, String] {
  let units = raw.code_units()
  let length = units.length()
  if length == 0 {
    return Err("JSON number representation must not be empty")
  }
  let mut index = 0
  if units[index].to_int() == 45 {
    index += 1
    if index >= length {
      return Err("JSON number representation is malformed")
    }
  }
  let first = units[index].to_int()
  if first == 48 {
    index += 1
    if index < length {
      let next = units[index].to_int()
      if next >= 48 && next <= 57 {
        return Err("JSON number representation must not contain a leading zero")
      }
    }
  } else if first >= 49 && first <= 57 {
    index += 1
    while index < length {
      let code = units[index].to_int()
      if code < 48 || code > 57 {
        break
      }
      index += 1
    }
  } else {
    return Err("JSON number representation is malformed")
  }
  if index < length && units[index].to_int() == 46 {
    index += 1
    let fraction_start = index
    while index < length {
      let code = units[index].to_int()
      if code < 48 || code > 57 {
        break
      }
      index += 1
    }
    if index == fraction_start {
      return Err("JSON number representation has no fractional digits")
    }
  }
  if index < length {
    let exponent_marker = units[index].to_int()
    if exponent_marker != 101 && exponent_marker != 69 {
      return Err("JSON number representation is malformed")
    }
    index += 1
    if index < length {
      let sign = units[index].to_int()
      if sign == 43 || sign == 45 {
        index += 1
      }
    }
    let exponent_start = index
    while index < length {
      let code = units[index].to_int()
      if code < 48 || code > 57 {
        return Err("JSON number representation has an invalid exponent")
      }
      index += 1
    }
    if index == exponent_start {
      return Err("JSON number representation has no exponent digits")
    }
  }
  if index != length {
    return Err("JSON number representation is malformed")
  }
  Ok(())
}

///|
/// Validates an already parsed JSON value without recursive traversal, so
/// programmatic library callers cannot bypass the same depth bound enforced
/// for text inputs.
fn validate_json_value_nesting_limit(
  value : Json,
  limit : Int32,
) -> Result[Unit, String] {
  let pending_values : Array[Json] = [value]
  let pending_depths : Array[Int32] = [0]
  let mut index = 0
  while index < pending_values.length() {
    let current = pending_values[index]
    let depth = pending_depths[index]
    index += 1
    let next_depth = depth + 1
    match current {
      Number(number, repr~) =>
        match repr {
          None =>
            if !number.is_finite() {
              return Err("JSON number must be finite")
            }
          Some(raw) =>
            match validate_json_number_repr(raw) {
              Ok(_) => ()
              Err(message) => return Err(message)
            }
        }
      Array(values) => {
        if next_depth > limit {
          return Err("JSON nesting depth exceeds the \{limit}-level limit")
        }
        for item in values {
          pending_values.push(item)
          pending_depths.push(next_depth)
        }
      }
      Object(values) => {
        if next_depth > limit {
          return Err("JSON nesting depth exceeds the \{limit}-level limit")
        }
        for _, item in values {
          pending_values.push(item)
          pending_depths.push(next_depth)
        }
      }
      _ => ()
    }
  }
  Ok(())
}
