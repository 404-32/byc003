///|
pub const MAX_JSON_NESTING_DEPTH : Int32 = 256

///|
/// Rejects excessive object/array nesting before the recursive JSON parser is
/// invoked. Strings and escaped quotes do not count toward nesting depth.
pub fn validate_json_nesting(input : StringView) -> Result[Unit, String] {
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
      if depth > MAX_JSON_NESTING_DEPTH {
        return Err("JSON nesting depth exceeds the 256-level limit")
      }
    } else if (unit == 125 || unit == 93) && depth > 0 {
      depth -= 1
    }
    index += 1
  }
  Ok(())
}
