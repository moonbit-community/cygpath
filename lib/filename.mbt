///|
/// A narrow name is allowed to contain invalid UTF-8. Keep its original bytes
/// until after mount lookup. A surrogate encoded on its own is always an error.
fn width(s : BytesView, i : Int32) -> Int32 {
  let a = s[i]
  if a < 128 {
    return 1
  }
  if a < 0xc2 || a > 0xf4 || i + 1 >= s.length() {
    return 0
  }
  let b = s[i + 1]
  if (b & 0xc0) != 0x80 {
    return 0
  }
  if a < 0xe0 {
    return 2
  }
  if (a == 0xe0 && b < 0xa0) || i + 2 >= s.length() || (s[i + 2] & 0xc0) != 0x80 {
    return 0
  }
  if a == 0xed && b >= 0xa0 {
    if b < 0xb0 &&
      i + 5 < s.length() &&
      s[i + 3] == 0xed &&
      s[i + 4] is (0xb0..<=0xbf) &&
      (s[i + 5] & 0xc0) == 0x80 {
      return 6
    }
    return -1
  }
  if a < 0xf0 {
    return 3
  }
  if (a == 0xf0 && b < 0x90) ||
    (a == 0xf4 && b >= 0x90) ||
    i + 3 >= s.length() ||
    (s[i + 3] & 0xc0) != 0x80 {
    return 0
  }
  4
}

///|
fn cesu(s : BytesView, i : Int32) -> Char {
  let hi = ((s[i + 1].to_int() & 15) << 6) | (s[i + 2].to_int() & 63)
  let lo = ((s[i + 4].to_int() & 15) << 6) | (s[i + 5].to_int() & 63)
  (0x10000 + (hi << 10) + lo).unsafe_to_char()
}

///|
fn bad_name(i : Int32) -> ConversionError {
  InvalidPath(reason="invalid UTF-8", offset=i)
}

///|
fn encode_text(path : String) -> Bytes raise ConversionError {
  for i = 0; i < path.length(); {
    match path[i] {
      0xd800..<=0xdbff if path.get(i + 1) is Some(0xdc00..<=0xdfff) =>
        continue i + 2
      0xd800..<=0xdfff =>
        raise InvalidPath(reason="isolated UTF-16 surrogate", offset=i)
      _ => continue i + 1
    }
  }
  @utf8.encode(path)
}

///|
fn reserved(b : Byte) -> Bool {
  b is (1..<=31 | b'"' | b'*' | b':' | b'<' | b'>' | b'?' | b'|')
}

///|
/// Convert Windows private-use escapes to individual filename bytes. Adjacent
/// escapes may assemble a valid UTF-8 name that matches a mount.
fn narrow(s : BytesView) -> Bytes raise ConversionError {
  let mut start = 0
  let buffer = @buffer.Buffer(capacity=0)
  for i = 0; i < s.length(); {
    let len = width(s, i)
    if len <= 0 {
      raise bad_name(i)
    }
    if len == 6 {
      buffer.write_bytesview(s[start:i])
      buffer.write_char_utf8(cesu(s, i))
      start = i + len
    } else if s[i] == 0xef && s[i + 1] is (0x80..<=0x83) {
      let escaped = ((s[i + 1] & 3) << 6) | (s[i + 2] & 63)
      if escaped >= 128 || reserved(escaped) || escaped is (b' ' | b'.') {
        buffer.write_bytesview(s[start:i])
        buffer.write_byte(escaped)
        start = i + len
      }
    }
    continue i + len
  }
  if start == 0 {
    return s.to_owned()
  }
  buffer.write_bytesview(s[start:])
  buffer.to_bytes()
}

///|
fn check_native_path(s : BytesView) -> Unit raise ConversionError {
  if s.is_empty() {
    raise EmptyPath
  }
  for i = 0, units = 0; i < s.length(); {
    if s[i] == 0 {
      raise InvalidPath(reason="NUL", offset=i)
    }
    if slash(s[i]) {
      continue i + 1, 0
    }
    let n = width(s, i)
    if n < 0 {
      raise bad_name(i)
    }
    let count = units + (if n >= 4 { 2 } else { 1 })
    if count > 255 {
      raise PathTooLong
    }
    continue i + n.max(1), count
  }
}

///|
/// Render a slash-separated native name. Only the drive colon is structural.
/// Check length in UTF-16 units, even when the CLI later uses a legacy codec.
fn render_native(
  s : BytesView,
  mixed~ : Bool,
  dos~ : Bool,
  extended~ : Bool,
  literal_colon~ : Bool,
) -> (Bytes, Int32) raise ConversionError {
  let separator : Byte = if mixed { b'/' } else { b'\\' }
  let drive = !literal_colon && has_drive(s)
  let buffer = @buffer.Buffer(capacity=s.length())
  let units = for i = 0, units = 0; i < s.length(); {
    let b = s[i]
    if b == b'/' {
      buffer.write_byte(separator)
    } else if b < 128 {
      let edge = dos &&
        (
          (b == b' ' && (i == 0 || s[i - 1] == b'/')) ||
          (b is (b'.' | b' ') && (i + 1 == s.length() || s[i + 1] == b'/'))
        )
      if edge || (reserved(b) && !(drive && i == 1)) {
        buffer.write_char_utf8((0xf000 + b.to_int()).unsafe_to_char())
      } else {
        buffer.write_byte(b)
      }
    } else {
      match width(s, i) {
        -1 => raise bad_name(i)
        0 => buffer.write_char_utf8((0xf000 + b.to_int()).unsafe_to_char())
        6 => {
          buffer.write_char_utf8(cesu(s, i))
          continue i + 6, units + 2
        }
        n => {
          buffer.write_bytesview(s[i:i + n])
          continue i + n, units + (if n == 4 { 2 } else { 1 })
        }
      }
    }
    continue i + 1, units + 1
  } nobreak {
    units
  }
  let name = buffer.to_bytes()
  if units >= 32767 {
    raise PathTooLong
  }
  if extended && units >= 260 {
    if drive && s.get(2) == Some(b'/') {
      return ((if mixed { b"//?/" } else { b"\\\\?\\" }) + name, units)
    }
    if s.has_prefix(b"//") {
      let prefix = if mixed { b"//?/UNC/" } else { b"\\\\?\\UNC\\" }
      return (prefix + name[2:].to_owned(), units)
    }
  }
  (name, units)
}
