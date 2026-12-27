///|
/// Single-name cygpath prepares a wide path before the runtime sees it.
/// An extended path without a drive is interpreted as UNC. Its three marker
/// units are dropped even when the caller supplied an ordinary long name.
fn wide_operand(s : BytesView) -> Bytes raise ConversionError {
  let extended = s.has_prefix(b"\\\\?\\")
  if !extended && (s.length() < 259 || s.has_prefix(b"\\\\") || has_drive(s)) {
    return narrow(s)
  }
  let raw = if extended { s[4:] } else { s }
  if has_drive(raw) {
    return narrow(raw)
  }
  let mut cut = 0
  let mut split = false
  let mut units = 0
  for i = 0; i < raw.length(); {
    let n = width(raw, i)
    if n <= 0 {
      raise bad_name(i)
    }
    if units < 3 {
      split = units == 2 && n >= 4
      cut = i + n
    }
    units += if n >= 4 { 2 } else { 1 }
    continue i + n
  }
  if !extended && units < 259 {
    return narrow(s)
  }
  if split {
    let low = if raw[cut - 4] >= 0xf0 {
      (raw[cut - 2] & 15) | 0xb0
    } else {
      raw[cut - 2]
    }
    let prefix : Bytes = [b'\\', 0xed, low, raw[cut - 1]]
    return prefix + narrow(raw[cut:])
  }
  b"\\" + narrow(raw[cut:])
}

///|
fn Context::absolute_windows(
  self : Context,
  path : Parsed,
  posix~ : Bool = false,
) -> Parsed raise ConversionError {
  match path.root {
    DriveRelative(d) => { ..path, root: Drive(d), }
    CurrentDrive => { ..path, root: Drive(self.drive()), }
    Relative => {
      let cwd = require_value(self.windows_cwd, "windows_cwd")
      parse(joined(if posix { narrow(cwd) } else { cwd }, path.tail), Windows)
    }
    _ => path
  }
}

///|
/// A plain absolute drive name can be normalized in one pass. Extended
/// prefixes, dot components, extra separators and non-ASCII encodings need
/// the full parser. Both paths still use the same ordered mount lookup.
fn drive_key(path : BytesView) -> Bytes? {
  if path.length() <= 3 ||
    !has_drive(path) ||
    !slash(path[2]) ||
    slash(path[path.length() - 1]) {
    return None
  }
  let mut simple = true
  let key = Bytes::makei(path.length(), i => {
    let b = path[i]
    if i == 0 {
      upper(b)
    } else {
      if b >= 128 || ((b == b'.' || slash(b)) && slash(path[i - 1])) {
        simple = false
      }
      if b == b'\\' {
        b'/'
      } else {
        b
      }
    }
  })
  if simple {
    Some(key)
  } else {
    None
  }
}

///|
fn Context::append_windows_as_posix(
  self : Context,
  out : @buffer.Buffer,
  path : BytesView,
  absolute~ : Bool,
  prefix~ : UnixPrefix,
  kind~ : WindowsInput,
) -> Unit raise ConversionError {
  let (key, slash_end, directory, unc) = if drive_key(path) is Some(key) {
    (key, false, false, None)
  } else {
    let input = if kind == Argument { wide_operand(path) } else { narrow(path) }
    if input.has_prefix(b"/") && !input.has_prefix(b"//") {
      return out.write_bytesview(slashify(input))
    }
    let parsed = parse(input, Windows)
    match parsed.root {
      Relative if !absolute => return out.write_bytesview(parsed.spelling)
      DriveRelative(_) if !absolute && !parsed.tail.is_empty() =>
        return out.write_bytesview(parsed.spelling)
      _ => ()
    }
    let absolute_path = self.absolute_windows(parsed, posix=true)
    let key = clean(absolute_path)
    let slash_end = parsed.spelling.has_suffix(b"/")
    let directory = slash_end ||
      parsed.spelling.has_suffix(b"/.") ||
      parsed.spelling.has_suffix(b"/..") ||
      parsed.spelling is (b"." | b"..")
    let unc = match absolute_path.root {
      NetworkRoot =>
        Some(
          if kind == ListMember || input.has_prefix(b"\\??\\") {
            slashify(input)
          } else {
            absolute_path.spelling
          },
        )
      Drive(_) => None
      _ => raise InvalidWindowsPrefix
    }
    (key, slash_end, directory, unc)
  }
  for mount in self.reverse {
    if matches(key, mount.windows, mount.case) {
      let rest = child(key, mount.windows.length())
      if rest.is_empty() &&
        slash_end &&
        mount.posix == b"/" &&
        self.profile == Cygwin {
        return out.write_bytesview(b"//")
      }
      out.write_bytesview(mount.posix)
      if rest.is_empty() {
        if slash_end && mount.posix != b"/" {
          out.write_byte(b'/')
        }
      } else {
        if mount.posix != b"/" {
          out.write_byte(b'/')
        }
        out.write_bytesview(rest)
        if directory {
          out.write_byte(b'/')
        }
      }
      return
    }
  }
  if unc is Some(spelling) {
    return out.write_bytesview(spelling)
  }
  let d = key[0]
  let base = if prefix == ProcCygdrive {
    b"/proc/cygdrive"
  } else {
    self.prefix
  }
  let suffix = key[3:]
  out.write_bytesview(base)
  if base != b"/" {
    out.write_byte(b'/')
  }
  out.write_byte(d + 32)
  if !suffix.is_empty() {
    out.write_byte(b'/')
    out.write_bytesview(suffix)
  }
  if slash_end || (directory && !suffix.is_empty()) {
    out.write_byte(b'/')
  }
}

///|
/// Use a measured native working directory for both syntaxes. Reverse mapping
/// selects the POSIX cwd first, so a relative request can cross a nested mount.
pub fn Context::with_native_cwd(
  self : Context,
  directory : String,
) -> Context raise ConversionError {
  let win = check_absolute(
    encode_text(directory),
    Windows,
    "windows_cwd",
    dots=true,
  )
  let posix = self.convert_bytes(win, from=Windows, to=Posix)
  {
    ..self,
    windows_cwd: Some(win),
    posix_cwd: Some(if posix == b"//" { b"/" } else { posix }),
  }
}
