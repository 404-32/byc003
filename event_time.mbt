///|
/// UTC-normalized event time used for deterministic chronology comparisons.
/// RFC 3339 inputs with more than nine fractional digits are truncated to
/// nanosecond precision. A `:60` leap second is accepted only when subtracting
/// its explicit offset lands on the known positive IERS leap-second instant at
/// 23:59:60 UTC; it carries a fractional offset into the following billion
/// nanoseconds so it sorts after `:59` and before the next minute. Unknown or
/// future dates require an explicit parser update when IERS announces a new
/// leap second; ingestion order resolves any remaining tie.
#derive(Eq, Compare, @debug.Debug)
pub(all) enum EventTimeKey {
  Invalid
  Instant(Int64, Int32)
}

///|
fn event_time_is_digit(unit : UInt16) -> Bool {
  unit >= 48 && unit <= 57
}

///|
fn event_time_two_digits(units : ArrayView[UInt16], offset : Int32) -> Int32? {
  if offset + 1 >= units.length() ||
    !event_time_is_digit(units[offset]) ||
    !event_time_is_digit(units[offset + 1]) {
    return None
  }
  Some((units[offset].to_int() - 48) * 10 + units[offset + 1].to_int() - 48)
}

///|
fn event_time_four_digits(units : ArrayView[UInt16], offset : Int32) -> Int32? {
  if offset + 3 >= units.length() {
    return None
  }
  let mut value = 0
  let mut index = offset
  while index <= offset + 3 {
    if !event_time_is_digit(units[index]) {
      return None
    }
    value = value * 10 + units[index].to_int() - 48
    index += 1
  }
  Some(value)
}

///|
fn event_time_days_in_month(year : Int32, month : Int32) -> Int32 {
  match month {
    2 =>
      if year % 400 == 0 || (year % 4 == 0 && year % 100 != 0) {
        29
      } else {
        28
      }
    4 | 6 | 9 | 11 => 30
    _ => 31
  }
}

///|
/// Civil-date conversion independent of the host timezone.
fn event_time_days_from_civil(
  year : Int32,
  month : Int32,
  day : Int32,
) -> Int64 {
  let mut adjusted_year = year.to_int64()
  if month <= 2 {
    adjusted_year -= 1L
  }
  let era = if adjusted_year >= 0L {
    adjusted_year / 400L
  } else {
    (adjusted_year - 399L) / 400L
  }
  let year_of_era = adjusted_year - era * 400L
  let mut shifted_month = month.to_int64()
  if month > 2 {
    shifted_month -= 3L
  } else {
    shifted_month += 9L
  }
  let day_of_year = (153L * shifted_month + 2L) / 5L + day.to_int64() - 1L
  let day_of_era = year_of_era * 365L +
    year_of_era / 4L -
    year_of_era / 100L +
    day_of_year
  era * 146097L + day_of_era - 719468L
}

///|
/// UTC base second (`23:59:59`) for a known positive leap-second insertion
/// day. Keep this list synchronized with the published IERS leap-second table.
fn event_time_is_known_leap_second_base(base_seconds : Int64) -> Bool {
  let day_end = 86_399L
  base_seconds == event_time_days_from_civil(1972, 6, 30) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1972, 12, 31) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1973, 12, 31) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1974, 12, 31) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1975, 12, 31) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1976, 12, 31) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1977, 12, 31) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1978, 12, 31) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1979, 12, 31) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1981, 6, 30) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1982, 6, 30) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1983, 6, 30) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1985, 6, 30) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1987, 12, 31) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1989, 12, 31) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1990, 12, 31) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1992, 6, 30) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1993, 6, 30) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1994, 6, 30) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1995, 12, 31) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1997, 6, 30) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(1998, 12, 31) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(2005, 12, 31) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(2008, 12, 31) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(2012, 6, 30) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(2015, 6, 30) * 86400L + day_end ||
  base_seconds == event_time_days_from_civil(2016, 12, 31) * 86400L + day_end
}

///|
/// Parses the RFC 3339 subset accepted by MoonLineage and converts it to a
/// UTC-normalized instant.
pub fn parse_event_time(value : StringView) -> EventTimeKey {
  let units = value.code_units()
  if units.length() < 20 ||
    units[4] != 45 ||
    units[7] != 45 ||
    (units[10] != 84 && units[10] != 116) ||
    units[13] != 58 ||
    units[16] != 58 {
    return Invalid
  }
  let year = event_time_four_digits(units, 0)
  let month = event_time_two_digits(units, 5)
  let day = event_time_two_digits(units, 8)
  let hour = event_time_two_digits(units, 11)
  let minute = event_time_two_digits(units, 14)
  let second = event_time_two_digits(units, 17)
  if year is None ||
    month is None ||
    day is None ||
    hour is None ||
    minute is None ||
    second is None {
    return Invalid
  }
  let year_value = year.unwrap()
  let month_value = month.unwrap()
  let day_value = day.unwrap()
  let hour_value = hour.unwrap()
  let minute_value = minute.unwrap()
  let second_value = second.unwrap()
  if month_value < 1 ||
    month_value > 12 ||
    day_value < 1 ||
    day_value > event_time_days_in_month(year_value, month_value) ||
    hour_value > 23 ||
    minute_value > 59 ||
    second_value > 60 {
    return Invalid
  }
  let mut index = 19
  let mut nanos = 0
  if index < units.length() && units[index] == 46 {
    index += 1
    let fraction_start = index
    let mut digits = 0
    let mut scale = 100000000
    while index < units.length() && event_time_is_digit(units[index]) {
      if digits < 9 {
        nanos += (units[index].to_int() - 48) * scale
        scale /= 10
        digits += 1
      }
      index += 1
    }
    if index == fraction_start {
      return Invalid
    }
  }
  if index >= units.length() {
    return Invalid
  }
  let mut offset_seconds = 0
  if units[index] == 90 || units[index] == 122 {
    if index + 1 != units.length() {
      return Invalid
    }
  } else {
    if units[index] != 43 && units[index] != 45 {
      return Invalid
    }
    let sign = if units[index] == 43 { 1 } else { -1 }
    let offset_hour = event_time_two_digits(units, index + 1)
    let colon = index + 3
    if offset_hour is None || colon >= units.length() || units[colon] != 58 {
      return Invalid
    }
    let offset_minute = event_time_two_digits(units, colon + 1)
    if offset_minute is None ||
      offset_hour.unwrap() > 23 ||
      offset_minute.unwrap() > 59 ||
      colon + 3 != units.length() {
      return Invalid
    }
    offset_seconds = sign *
      (offset_hour.unwrap() * 3600 + offset_minute.unwrap() * 60)
  }
  let leap_nanos = if second_value == 60 { 1_000_000_000 } else { 0 }
  let comparable_second = if second_value == 60 { 59 } else { second_value }
  let seconds = event_time_days_from_civil(year_value, month_value, day_value) *
    86400L +
    (hour_value * 3600 + minute_value * 60 + comparable_second).to_int64() -
    offset_seconds.to_int64()
  if second_value == 60 && !event_time_is_known_leap_second_base(seconds) {
    return Invalid
  }
  Instant(seconds, nanos + leap_nanos)
}

///|
/// Validates the extra restrictions imposed by `openlineage-python 1.55.0`
/// (Python `datetime`): year `0000` and known RFC 3339 leap seconds are not
/// representable.
pub fn validate_openlineage_python_time(
  value : StringView,
) -> Result[Unit, String] {
  if parse_event_time(value) is Invalid {
    return Err("expected RFC 3339 date-time")
  }
  let units = value.code_units()
  if units.length() >= 4 &&
    units[0].to_int() == 48 &&
    units[1].to_int() == 48 &&
    units[2].to_int() == 48 &&
    units[3].to_int() == 48 {
    return Err(
      "eventTime year 0000 is not accepted by openlineage-python 1.55.0",
    )
  }
  if units.length() >= 19 &&
    units[17].to_int() == 54 &&
    units[18].to_int() == 48 {
    return Err(
      "eventTime leap second :60 is not accepted by openlineage-python 1.55.0",
    )
  }
  Ok(())
}
