///|
pub(all) suberror UnsupportedCodePage {
  UnsupportedCodePage(Int32)
}

///|
pub fn supported(codepage : Int32) -> Bool {
  codepage != 29001 &&
  (codepage == 65001 || codepage_table(codepage) is Some(_))
}

///|
fn join_chunks(chunks : Array[Bytes]) -> Bytes {
  let output = @buffer.Buffer()
  for chunk in chunks {
    output.write_bytesview(chunk)
  }
  output.to_bytes()
}

///|
fn word(table : Bytes, offset : Int32) -> Int32 {
  (table[offset].to_int() << 8) | table[offset + 1].to_int()
}

///|
fn lookup(table : Bytes, scalar : Int32, fallback : Int32) -> Int32 {
  for lower = 0, upper = table.length() / 4; lower < upper; {
    let middle = lower + (upper - lower) / 2
    let candidate = word(table, middle * 4)
    if scalar == candidate {
      return word(table, middle * 4 + 2)
    } else if scalar < candidate {
      continue lower, middle
    } else {
      continue middle + 1, upper
    }
  } nobreak {
    fallback
  }
}

///|
/// Encode explicit numeric Windows code pages using frozen Microsoft best-fit
/// mapping data. No platform codec, locale detection, or FFI participates.
pub fn encode(
  text : String,
  codepage : Int32,
) -> Bytes raise UnsupportedCodePage {
  if codepage == 65001 {
    return @utf8.encode(text)
  }
  // Europa 3's published table is retained as data. The observed upstream
  // empty payload does not establish conversion semantics: cygpath ignores
  // Windows conversion failures and may then read an uninitialized buffer.
  if codepage == 29001 {
    raise UnsupportedCodePage(codepage)
  }
  guard codepage_table(codepage) is Some((table, fallback)) else {
    raise UnsupportedCodePage(codepage)
  }
  let output = @buffer.Buffer()
  // Windows' legacy tables map UTF-16 words independently. A supplementary
  // character therefore uses two default characters, one for each surrogate.
  for unit in text.code_units() {
    let encoded = lookup(table, unit.to_int(), fallback)
    if encoded > 255 {
      output.write_byte((encoded >> 8).to_byte())
    }
    output.write_byte((encoded & 255).to_byte())
  }
  output.to_bytes()
}
