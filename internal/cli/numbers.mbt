///|
/// Decimal code pages, base-detected folder IDs, and hexadecimal handle
/// prefixes use C integer syntax. Keep overflow and suffix rules local.
fn number(input : String, radix~ : Int32, prefix~ : Bool = false) -> UInt64? {
  let raw = input.trim_start(chars=" \t\n\r\u000b\u000c")
  let negative = raw.has_prefix("-")
  let s = if negative || raw.has_prefix("+") { raw[1:] } else { raw }
  let hex = (radix == 0 || radix == 16) &&
    (s.has_prefix("0x") || s.has_prefix("0X"))
  let base = if hex {
    16
  } else if radix != 0 {
    radix
  } else if s.has_prefix("0") {
    8
  } else {
    10
  }
  let start = if hex { 2 } else { 0 }
  if s.length() == start {
    return if prefix { Some(0) } else { None }
  }
  let mut result = 0UL
  let mut overflow = false
  for i in start..<s.length() {
    let digit = match s[i] {
      '0'..<='9' => s[i].to_int() - 48
      'a'..<='f' => s[i].to_int() - 87
      'A'..<='F' => s[i].to_int() - 55
      _ => 16
    }
    if digit >= base {
      if prefix {
        break
      }
      return None
    }
    let d = digit.to_uint64()
    if result > (0xffffffffffffffffUL - d) / base.to_uint64() {
      overflow = true
    }
    result = result * base.to_uint64() + d
  }
  if overflow {
    Some(0xffffffffffffffffUL)
  } else if negative {
    Some(0UL - result)
  } else {
    Some(result)
  }
}

///|
priv enum Page {
  Utf8
  Legacy(UInt32)
  System(String)
}

///|
fn parse_page(value : String) -> Page? {
  match value.to_upper() {
    "UTF-8" | "UTF8" => Some(Utf8)
    "ANSI" | "OEM" as which => Some(System(which))
    _ =>
      match number(value, radix=10) {
        None => None
        Some(v) =>
          match v.to_uint() {
            0 | 65001 => Some(Utf8)
            id => Some(Legacy(id))
          }
      }
  }
}
