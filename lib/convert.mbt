///|
/// Convert one path with explicit input syntax. Use convert_bytes to keep
/// non-Unicode POSIX names lossless.
pub fn Context::convert(
  self : Context,
  path : String,
  from~ : InputSyntax,
  to~ : OutputFormat,
  absolute~ : Bool = false,
  unix_prefix~ : UnixPrefix = Configured,
) -> String raise ConversionError {
  text(
    self.convert_bytes(encode_text(path), from~, to~, absolute~, unix_prefix~),
  )
}

///|
/// Convert a single narrow filename. Windows output is UTF-8. POSIX output
/// may contain arbitrary nonzero bytes. WindowsInput selects the handling
/// of extended prefixes and long names in Windows to POSIX conversion.
pub fn Context::convert_bytes(
  self : Context,
  path : BytesView,
  from~ : InputSyntax,
  to~ : OutputFormat,
  absolute~ : Bool = false,
  unix_prefix~ : UnixPrefix = Configured,
  windows_input~ : WindowsInput = Path,
) -> Bytes raise ConversionError {
  if to == Posix {
    let out = @buffer.Buffer(capacity=path.length() + 16)
    self.append_posix(out, path, from~, absolute~, unix_prefix~, windows_input~)
    return out.to_bytes()
  }
  let mapped = self.resolve(path, from~, absolute~)
  let (value, units) = mapped.render(mixed=to == Mixed)
  if !absolute &&
    units >= 260 &&
    mapped.node == FileSystem &&
    !mapped.key.has_prefix(b"//") &&
    !(has_drive(mapped.key) && mapped.key.get(2) == Some(b'/')) {
    return self.forward_path(path, from, true).render(mixed=to == Mixed).0
  }
  value
}

///|
/// Convert a Windows argument with the single-name wide API's length rule.
/// Unlike the text API this preserves escaped bytes in the result.
pub fn Context::windows_to_posix_bytes(
  self : Context,
  path : String,
  absolute~ : Bool = false,
  unix_prefix~ : UnixPrefix = Configured,
) -> Bytes raise ConversionError {
  self.convert_bytes(
    encode_text(path),
    from=Windows,
    to=Posix,
    absolute~,
    unix_prefix~,
    windows_input=Argument,
  )
}

///|
/// Enumerate a PATH list in its source grammar. Keep original indices even
/// when empty Windows entries disappear from POSIX output.
pub fn InputSyntax::members(
  self : InputSyntax,
  names : BytesView,
  to~ : OutputFormat,
) -> Iter[(Int32, BytesView)] {
  let delimiter = if self == Windows { b';' } else { b':' }
  let mut start = 0
  let mut index = 0
  Iter(fn() {
    while start <= names.length() {
      let begin = start
      while start < names.length() && names[start] != delimiter {
        start += 1
      }
      let item = names[begin:start]
      start += 1
      index += 1
      if item.is_empty() {
        match (self, to) {
          (Windows, Posix) => continue
          (Posix, Windows | Mixed) => return Some((index - 1, b"."))
          _ => ()
        }
      }
      return Some((index - 1, item))
    }
    None
  })
}

///|
/// Convert all entries atomically. No quoting or delimiter escaping is
/// applied. Failure identifies the original zero-based member.
pub fn Context::convert_list(
  self : Context,
  paths : String,
  from~ : InputSyntax,
  to~ : OutputFormat,
  absolute~ : Bool = false,
  unix_prefix~ : UnixPrefix = Configured,
  recognize_windows~ : Bool = false,
) -> String raise ConversionError {
  let result = StringBuilder()
  let mut first = true
  for (index, name) in from.members(encode_text(paths), to~) {
    if !first {
      result.write_char(if to == Posix { ':' } else { ';' })
    }
    first = false
    if name.is_empty() {
      continue
    }
    let detect = recognize_windows &&
      from == Posix &&
      name.find(b"\\") is Some(_)
    let base = absolute ||
      (detect && name.has_prefix(b"\\") && !name.has_prefix(b"\\\\"))
    try {
      let converted = self.convert_bytes(
        name,
        from=if detect { Windows } else { from },
        to~,
        absolute=base,
        unix_prefix~,
        windows_input=ListMember,
      )
      result.write_string(text(converted))
    } catch {
      e => raise ListEntryError(index~, e)
    }
  }
  result.to_string()
}

///|
/// Append one POSIX path without a delimiter. Failure leaves the buffer
/// unchanged, so callers can share a destination across a stream of names.
pub fn Context::append_posix(
  self : Context,
  out : @buffer.Buffer,
  path : BytesView,
  from~ : InputSyntax,
  absolute~ : Bool = false,
  unix_prefix~ : UnixPrefix = Configured,
  windows_input~ : WindowsInput = Path,
) -> Unit raise ConversionError {
  if path.is_empty() {
    raise EmptyPath
  }
  if path.find(b"\x00") is Some(offset) {
    raise InvalidPath(reason="NUL", offset~)
  }
  if from == Windows {
    return self.append_windows_as_posix(
      out,
      path,
      absolute~,
      prefix=unix_prefix,
      kind=windows_input,
    )
  }
  let parsed = parse(path, Posix)
  if parsed.root is Relative && !absolute {
    return out.write_bytesview(relative_key(parsed))
  }
  let full = if parsed.root is Relative {
    parse(joined(require_value(self.posix_cwd, "posix_cwd"), path), Posix)
  } else {
    parsed
  }
  let key = self.posix_key(full)
  let node = self.classify(key)
  if node is (Virtual(directory=false) | NullDevice) &&
    (full.spelling.has_suffix(b"/") || full.spelling.has_suffix(b"/.")) {
    raise NotDirectory
  }
  out.write_bytesview(terminated(key, full.spelling.has_suffix(b"/")))
}
