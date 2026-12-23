///|
fn uri_is_ascii_alpha(unit : UInt16) -> Bool {
  (unit >= 65 && unit <= 90) || (unit >= 97 && unit <= 122)
}

///|
fn uri_is_ascii_digit(unit : UInt16) -> Bool {
  unit >= 48 && unit <= 57
}

///|
fn uri_is_ascii_hex(unit : UInt16) -> Bool {
  uri_is_ascii_digit(unit) ||
  (unit >= 65 && unit <= 70) ||
  (unit >= 97 && unit <= 102)
}

///|
fn uri_is_unreserved(unit : UInt16) -> Bool {
  uri_is_ascii_alpha(unit) ||
  uri_is_ascii_digit(unit) ||
  unit == 45 ||
  unit == 46 ||
  unit == 95 ||
  unit == 126
}

///|
fn uri_is_sub_delim(unit : UInt16) -> Bool {
  match unit {
    33 | 36 | 38 | 39 | 40 | 41 | 42 | 43 | 44 | 59 | 61 => true
    _ => false
  }
}

///|
priv enum UriComponent {
  UserInfo
  Host
  Path
  Query
}

///|
fn uri_component_accepts(kind : UriComponent, unit : UInt16) -> Bool {
  let pchar = uri_is_unreserved(unit) ||
    uri_is_sub_delim(unit) ||
    unit == 58 ||
    unit == 64
  match kind {
    UserInfo => uri_is_unreserved(unit) || uri_is_sub_delim(unit) || unit == 58
    Host => uri_is_unreserved(unit) || uri_is_sub_delim(unit)
    Path => pchar || unit == 47
    Query => pchar || unit == 47 || unit == 63
  }
}

///|
fn uri_validate_component(
  units : ArrayView[UInt16],
  start : Int32,
  end : Int32,
  kind : UriComponent,
) -> Bool {
  let mut index = start
  while index < end {
    let unit = units[index]
    if unit == 37 {
      if index + 2 >= end ||
        !uri_is_ascii_hex(units[index + 1]) ||
        !uri_is_ascii_hex(units[index + 2]) {
        return false
      }
      index += 3
    } else if uri_component_accepts(kind, unit) {
      index += 1
    } else {
      return false
    }
  }
  true
}

///|
fn uri_validate_zone_id(
  units : ArrayView[UInt16],
  start : Int32,
  end : Int32,
) -> Bool {
  if start >= end {
    return false
  }
  let mut index = start
  while index < end {
    let unit = units[index]
    if unit == 37 {
      if index + 2 >= end ||
        !uri_is_ascii_hex(units[index + 1]) ||
        !uri_is_ascii_hex(units[index + 2]) {
        return false
      }
      index += 3
    } else if uri_is_unreserved(unit) {
      index += 1
    } else {
      return false
    }
  }
  true
}

///|
fn uri_is_ipv4_group(
  units : ArrayView[UInt16],
  start : Int32,
  end : Int32,
) -> Bool {
  let mut parts = 0
  let mut digits = 0
  let mut value = 0
  let mut leading_zero = false
  let mut index = start
  while index < end {
    let unit = units[index]
    if uri_is_ascii_digit(unit) {
      if digits == 0 {
        leading_zero = unit == 48
      }
      value = value * 10 + unit.to_int() - 48
      digits += 1
      if (digits > 1 && leading_zero) || digits > 3 || value > 255 {
        return false
      }
    } else if unit == 46 {
      if digits == 0 || parts >= 3 {
        return false
      }
      parts += 1
      digits = 0
      value = 0
      leading_zero = false
    } else {
      return false
    }
    index += 1
  }
  digits > 0 && parts == 3
}

///|
fn uri_validate_ipv6_address(
  units : ArrayView[UInt16],
  start : Int32,
  end : Int32,
) -> Bool {
  if start >= end {
    return false
  }
  let mut index = start
  let mut groups = 0
  let mut compression = false
  let mut ipv4 = false
  while index < end {
    if units[index] == 58 {
      if index + 1 < end && units[index + 1] == 58 && !compression {
        compression = true
        index += 2
        if index == end {
          break
        }
        continue
      }
      return false
    }
    let group_start = index
    while index < end && units[index] != 58 {
      index += 1
    }
    let group_length = index - group_start
    if group_length == 0 {
      return false
    }
    let mut has_dot = false
    let mut scan = group_start
    while scan < index {
      if units[scan] == 46 {
        has_dot = true
        break
      }
      scan += 1
    }
    if has_dot {
      if index != end || ipv4 || !uri_is_ipv4_group(units, group_start, index) {
        return false
      }
      ipv4 = true
      groups += 2
    } else {
      if group_length > 4 {
        return false
      }
      let mut hex_index = group_start
      while hex_index < index {
        if !uri_is_ascii_hex(units[hex_index]) {
          return false
        }
        hex_index += 1
      }
      groups += 1
    }
    if index == end {
      break
    }
    if index + 1 < end && units[index + 1] == 58 {
      if compression {
        return false
      }
      compression = true
      index += 2
      if index == end {
        break
      }
    } else {
      index += 1
      if index == end {
        return false
      }
    }
  }
  if compression {
    groups < 8
  } else {
    groups == 8
  }
}

///|
fn uri_validate_ip_literal(
  units : ArrayView[UInt16],
  start : Int32,
  end : Int32,
) -> Bool {
  if start >= end {
    return false
  }
  if units[start] == 118 || units[start] == 86 {
    let mut index = start + 1
    let version_start = index
    while index < end && uri_is_ascii_hex(units[index]) {
      index += 1
    }
    if index == version_start || index >= end || units[index] != 46 {
      return false
    }
    index += 1
    let tail_start = index
    while index < end {
      let unit = units[index]
      if uri_is_unreserved(unit) || uri_is_sub_delim(unit) || unit == 58 {
        index += 1
      } else {
        return false
      }
    }
    return index > tail_start
  }
  let mut address_end = end
  let mut zone_start = -1
  let mut index = start
  while index < end {
    if units[index] == 37 {
      if index + 3 >= end || units[index + 1] != 50 || units[index + 2] != 53 {
        return false
      }
      address_end = index
      zone_start = index + 3
      break
    }
    index += 1
  }
  if !uri_validate_ipv6_address(units, start, address_end) {
    return false
  }
  if zone_start >= 0 {
    uri_validate_zone_id(units, zone_start, end)
  } else {
    true
  }
}

///|
fn uri_all_digits(
  units : ArrayView[UInt16],
  start : Int32,
  end : Int32,
) -> Bool {
  let mut index = start
  while index < end {
    if !uri_is_ascii_digit(units[index]) {
      return false
    }
    index += 1
  }
  true
}

///|
fn uri_validate_authority(
  units : ArrayView[UInt16],
  start : Int32,
  end : Int32,
) -> Bool {
  let mut at = -1
  let mut index = start
  while index < end {
    if units[index] == 64 {
      if at >= 0 {
        return false
      }
      at = index
    }
    index += 1
  }
  let host_start = if at >= 0 {
    if !uri_validate_component(units, start, at, UserInfo) {
      return false
    }
    at + 1
  } else {
    start
  }
  if host_start < end && units[host_start] == 91 {
    let mut close = host_start + 1
    while close < end && units[close] != 93 {
      close += 1
    }
    if close >= end || !uri_validate_ip_literal(units, host_start + 1, close) {
      return false
    }
    if close + 1 == end {
      return true
    }
    if units[close + 1] != 58 {
      return false
    }
    return uri_all_digits(units, close + 2, end)
  }
  let mut colon = -1
  index = host_start
  while index < end {
    if units[index] == 58 {
      if colon >= 0 {
        return false
      }
      colon = index
    }
    index += 1
  }
  let host_end = if colon >= 0 { colon } else { end }
  if !uri_validate_component(units, host_start, host_end, Host) {
    return false
  }
  if colon >= 0 && !uri_all_digits(units, colon + 1, end) {
    return false
  }
  true
}

///|
/// RFC 3986 ASCII URI syntax guard for OpenLineage producer and facet URLs.
/// Validates component character classes, userinfo/host/port structure,
/// bracketed IP literals, percent escapes, and at most one fragment delimiter.
fn looks_like_uri(value : String) -> Bool {
  let units = value.code_units()
  if units.length() < 2 || !uri_is_ascii_alpha(units[0]) {
    return false
  }
  let mut index = 1
  while index < units.length() && units[index] != 58 {
    let unit = units[index]
    if !(uri_is_ascii_alpha(unit) ||
      uri_is_ascii_digit(unit) ||
      unit == 43 ||
      unit == 45 ||
      unit == 46) {
      return false
    }
    index += 1
  }
  if index >= units.length() || units[index] != 58 {
    return false
  }
  let rest_start = index + 1
  let mut fragment_start = -1
  index = rest_start
  while index < units.length() {
    if units[index] == 35 {
      fragment_start = index
      break
    }
    index += 1
  }
  let before_fragment = if fragment_start >= 0 {
    fragment_start
  } else {
    units.length()
  }
  let mut query_start = -1
  index = rest_start
  while index < before_fragment {
    if units[index] == 63 {
      query_start = index
      break
    }
    index += 1
  }
  let hierarchy_end = if query_start >= 0 {
    query_start
  } else {
    before_fragment
  }
  if query_start >= 0 &&
    !uri_validate_component(units, query_start + 1, before_fragment, Query) {
    return false
  }
  if fragment_start >= 0 &&
    !uri_validate_component(units, fragment_start + 1, units.length(), Query) {
    return false
  }
  if hierarchy_end - rest_start >= 2 &&
    units[rest_start] == 47 &&
    units[rest_start + 1] == 47 {
    let authority_start = rest_start + 2
    let mut slash = authority_start
    while slash < hierarchy_end && units[slash] != 47 {
      slash += 1
    }
    if !uri_validate_authority(units, authority_start, slash) {
      return false
    }
    if slash < hierarchy_end &&
      !uri_validate_component(units, slash, hierarchy_end, Path) {
      return false
    }
    return true
  }
  uri_validate_component(units, rest_start, hierarchy_end, Path)
}

///|
fn looks_like_uuid(value : String) -> Bool {
  if value.length() != 36 {
    return false
  }
  let units = value.code_units()
  let mut index = 0
  while index < 36 {
    let unit = units[index]
    let is_hyphen = index == 8 || index == 13 || index == 18 || index == 23
    if is_hyphen {
      if unit != 45 {
        return false
      }
    } else if !((unit >= 48 && unit <= 57) ||
      (unit >= 65 && unit <= 70) ||
      (unit >= 97 && unit <= 102)) {
      return false
    }
    index += 1
  }
  true
}

///|
fn validate_uri(
  object : Map[String, Json],
  key : String,
  path : String,
) -> Result[String, String] {
  match required_string(object, key, path) {
    Ok(value) =>
      if looks_like_uri(value) {
        Ok(value)
      } else {
        Err("\{path}.\{key}: expected URI")
      }
    Err(message) => Err(message)
  }
}

///|
fn validate_facets(
  facets : Map[String, Json],
  path : String,
  supports_deleted : Bool,
) -> Result[Unit, String] {
  for key, value in facets {
    let facet_path = "\{path}.\{key}"
    let facet = match expect_object(value, facet_path) {
      Ok(value) => value
      Err(message) => return Err(message)
    }
    match validate_uri(facet, "_producer", facet_path) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    match validate_uri(facet, "_schemaURL", facet_path) {
      Ok(_) => ()
      Err(message) => return Err(message)
    }
    if supports_deleted {
      match facet.get("_deleted") {
        None | Some(True) | Some(False) => ()
        Some(_) => return Err("\{facet_path}._deleted: expected boolean")
      }
    }
  }
  Ok(())
}
