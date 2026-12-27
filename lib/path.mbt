///|
/// Root recognition precedes component normalization. The original slashified
/// spelling is still needed for non-mounted UNC paths and relative -u input.
priv struct Parsed {
  root : Root
  tail : BytesView
  spelling : Bytes
}

///|
fn slashify(s : BytesView) -> Bytes {
  if s.find(b"\\") is None {
    return s.to_owned()
  }
  Bytes::makei(s.length(), i => if s[i] == b'\\' { b'/' } else { s[i] })
}

///|
fn parse(s : BytesView, source : InputSyntax) -> Parsed raise ConversionError {
  let path = if source == Windows { slashify(s) } else { s.to_owned() }
  let name = if source == Windows &&
    (path.has_prefix(b"//?/") || path.has_prefix(b"/??/")) {
    match path[4:] {
      [.. b"UNC/", .. unc] => b"//" + unc.to_owned()
      drive if has_drive(drive) && (drive.length() == 2 || drive[2] == b'/') =>
        drive.to_owned()
      _ => raise InvalidWindowsPrefix
    }
  } else {
    path
  }
  if source == Windows && has_drive(name) {
    let d = upper(name[0])
    return if name.get(2) == Some(b'/') {
      { root: Drive(d), tail: name[3:], spelling: name, }
    } else {
      { root: DriveRelative(d), tail: name[2:], spelling: name, }
    }
  }
  if name.has_prefix(b"//") && (source == Windows || name.get(2) != Some(b'/')) {
    return { root: NetworkRoot, tail: name[2:], spelling: name, }
  }
  if name.has_prefix(b"/") {
    return {
      root: if source == Posix {
        PosixRoot
      } else {
        CurrentDrive
      },
      tail: name[1:],
      spelling: name,
    }
  }
  { root: Relative, tail: name[:], spelling: name, }
}

///|
fn Root::prefix(self : Root) -> Bytes {
  match self {
    Relative => b""
    PosixRoot | CurrentDrive => b"/"
    Drive(d) => [d, b':', b'/']
    DriveRelative(d) => [d, b':']
    NetworkRoot => b"//"
  }
}

///|
fn components(s : BytesView) -> Iter[BytesView] {
  let mut i = 0
  Iter(fn() {
    while i < s.length() && s[i] == b'/' {
      i += 1
    }
    if i == s.length() {
      return None
    }
    let start = i
    while i < s.length() && s[i] != b'/' {
      i += 1
    }
    Some(s[start:i])
  })
}

///|
/// Canonical keys have no final separator except for /, // and X:/ .
fn assemble(root : Root, parts : Array[BytesView]) -> Bytes {
  let buffer = @buffer.from_bytes(root.prefix())
  for index, part in parts {
    if index > 0 {
      buffer.write_byte(b'/')
    }
    buffer.write_bytesview(part)
  }
  buffer.to_bytes()
}

///|
fn joined(base : BytesView, name : BytesView) -> Bytes {
  if name.is_empty() {
    return base.to_owned()
  }
  if base.is_empty() {
    return name.to_owned()
  }
  let buffer = @buffer.Buffer(capacity=base.length() + name.length() + 1)
  buffer.write_bytesview(base)
  if !base.has_suffix(b"/") && !name.has_prefix(b"/") {
    buffer.write_byte(b'/')
  }
  if base.has_suffix(b"/") && name.has_prefix(b"/") {
    buffer.write_bytesview(name[1:])
  } else {
    buffer.write_bytesview(name)
  }
  buffer.to_bytes()
}

///|
fn terminated(name : Bytes, trailing : Bool) -> Bytes {
  if trailing && !name.has_suffix(b"/") {
    name + b"/"
  } else {
    name
  }
}

///|
fn is_below(name : BytesView, base : BytesView) -> Bool {
  name.has_prefix(base) && boundary(name, base)
}

///|
fn boundary(name : BytesView, base : BytesView) -> Bool {
  name.length() == base.length() ||
  base.has_suffix(b"/") ||
  name.get(base.length()) == Some(b'/')
}

///|
fn child(name : BytesView, offset : Int32) -> BytesView {
  let rest = name[offset:]
  rest.strip_prefix(b"/").unwrap_or(rest)
}

///|
fn clean(parsed : Parsed, reject_dots? : String) -> Bytes raise ConversionError {
  if parsed.canonical() {
    return parsed.spelling
  }
  let parts : Array[BytesView] = []
  for piece in components(parsed.tail) {
    match piece {
      b"." | b".." if reject_dots is Some(field) =>
        raise InvalidContext(field~, reason="dot components are not allowed")
      b"." => ()
      b".." => ignore(parts.pop())
      _ => parts.push(piece)
    }
  }
  assemble(parsed.root, parts)
}

///|
/// A parsed drive can be a promoted drive-relative or current-drive path.
/// Reuse the original spelling only when its root already agrees.
fn Parsed::canonical(self : Parsed) -> Bool {
  match self.root {
    Drive(d) if self.spelling.get(0) != Some(d) ||
      self.spelling.get(2) != Some(b'/') => return false
    Relative | DriveRelative(_) | CurrentDrive => return false
    _ => ()
  }
  let tail = self.tail
  if tail.is_empty() {
    return true
  }
  !tail.has_prefix(b"/") &&
  !tail.has_suffix(b"/") &&
  !tail.has_prefix(b".") &&
  tail.find(b"//") is None &&
  tail.find(b"/.") is None
}

///|
fn check_absolute(
  path : BytesView,
  syntax : InputSyntax,
  field : String,
  dots~ : Bool = false,
) -> Bytes raise ConversionError {
  if path.is_empty() ||
    path.find(b"\x00") is Some(_) ||
    (syntax == Posix && path.find(b"\\") is Some(_)) {
    raise InvalidContext(field~, reason="invalid path")
  }
  let parsed = parse(path, syntax) catch {
    _ => raise InvalidContext(field~, reason="invalid root")
  }
  match (syntax, parsed.root) {
    (Windows, Drive(_)) | (Posix, PosixRoot) => ()
    (Windows, NetworkRoot) if !parsed.tail.has_prefix(b"/") => {
      let pair = components(parsed.tail).take(2).collect()
      guard pair is [server, share] &&
        !(server is (b"." | b".." | b"?")) &&
        !(share is (b"." | b"..")) else {
        raise InvalidContext(field~, reason="UNC server and share required")
      }
    }
    _ => raise InvalidContext(field~, reason="absolute path required")
  }
  let key = clean(parsed, reject_dots?=if dots { None } else { Some(field) })
  if parsed.root is NetworkRoot && components(key[2:]).take(2).count() < 2 {
    raise InvalidContext(field~, reason="UNC share required")
  }
  key
}
