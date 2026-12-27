///|
pub(all) suberror EncodeError {
  Unsupported
  InvalidCharacter
  Unterminated
}

///|
fn word(data : Bytes, offset : Int32) -> Int32 {
  (data[offset].to_int() << 8) | data[offset + 1].to_int()
}

///|
/// A high byte selects a block, then each low nibble selects one word.
/// Identical 16-word blocks share storage, including the default mapping.
type Table = FixedArray[Bytes]

///|
fn mapped(data : Table, unit : Int32) -> Int32 {
  let page = word(data[0], (unit >> 8) * 2) * 32
  let row = word(data[page >> 12], (page & 4095) + ((unit >> 4) & 15) * 2) * 32
  word(data[row >> 12], (row & 4095) + (unit & 15) * 2)
}

///|
fn emit(buf : @buffer.Buffer, value : Int32) -> Unit {
  if value > 255 {
    buf.write_byte((value >> 8).to_byte())
  }
  buf.write_byte(value.to_byte())
}

///|
fn legacy(data : Table, s : String) -> Bytes {
  let out = @buffer.Buffer(capacity=s.length())
  for unit in s.code_units() {
    emit(out, mapped(data, unit.to_int()))
  }
  out.to_bytes()
}

///|
/// Encode one complete Windows name or list. Stateful encodings reset between
/// operands. Cygpath prints the bytes preceding the first encoded NUL.
pub fn encode(s : String, id : Int32) -> Bytes raise EncodeError {
  let bytes = match id {
    0 | 65001 => return @utf8.encode(s)
    65000 => utf7(s)
    54936 => gb18030(s)
    57002..<=57011 => iscii(s, id - 57000)
    50220..<=50222 => japanese(s, id)
    50225 | 50227 | 50229 => shifted(s, id)
    52936 => hz(s)
    42 =>
      Bytes::makei(s.length(), fn(i) raise EncodeError {
        match s[i] {
          0..<=31 | 0xf020..<=0xf0ff => s[i].to_byte()
          _ => raise InvalidCharacter
        }
      })
    _ => {
      let selector = match id {
        38598 => 28598
        51949 => 20949
        _ => id
      }
      guard table(selector) is Some(t) else { raise Unsupported }
      legacy(t, s)
    }
  }
  if id is (55000..<=55004) && bytes.length() >= 32768 {
    raise Unterminated
  }
  if bytes.find(b"\x00") is Some(end) {
    return bytes[:end].to_owned()
  }
  if id is (55000..<=55004) {
    raise Unterminated
  }
  bytes
}

///|
fn direct(unit : UInt16) -> Bool {
  unit
  is ('a'..<='z'
  | 'A'..<='Z'
  | '0'..<='9'
  | '\''
  | '('
  | ')'
  | ','
  | '-'
  | '.'
  | '/'
  | ':'
  | '?'
  | ' '
  | '\t'
  | '\n'
  | '\r')
}

///|
fn utf7(s : String) -> Bytes {
  let out = @buffer.Buffer()
  for i = 0; i < s.length(); {
    if direct(s[i]) {
      out.write_byte(s[i].to_byte())
      continue i + 1
    }
    out.write_byte(b'+')
    let mut end = i
    while end < s.length() && !direct(s[end]) && s[end] != '+' {
      end += 1
    }
    if end > i {
      let wide = @utf16.encode(s[i:end], endianness=Big)
      out.write_string_utf8(@base64.encode(wide, padding=false))
    }
    out.write_byte(b'-')
    continue end.max(i + 1)
  }
  out.to_bytes()
}
