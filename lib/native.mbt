///|
/// Result of lexical mapping, before filesystem checks or output encoding.
/// The raw key retains narrow filename bytes for suffix lookup and fstab.
pub struct NativePath {
  node : Node
  text_mode : Bool
  dos_names : Bool
  case : MountCase
  key : Bytes
  priv literal_colon : Bool
}

///|
fn native(
  key : Bytes,
  node~ : Node = FileSystem,
  text_mode~ : Bool = false,
  dos_names~ : Bool = false,
  case~ : MountCase = Sensitive,
  literal_colon~ : Bool = false,
) -> NativePath {
  { node, key, text_mode, dos_names, case, literal_colon, }
}

///|
fn NativePath::render(
  self : NativePath,
  mixed~ : Bool,
  extended~ : Bool = true,
) -> (Bytes, Int32) raise ConversionError {
  match self.node {
    NullDevice => {
      let name = if mixed {
        b"//./GLOBALROOT/Device/Null"
      } else {
        b"\\\\.\\GLOBALROOT\\Device\\Null"
      }
      (name, name.length())
    }
    Virtual(_) => {
      let name = if !mixed && self.key.has_suffix(b"/") {
        self.key[:self.key.length() - 1].to_owned() + b"\\"
      } else {
        self.key
      }
      (name, name.length())
    }
    _ =>
      render_native(
        self.key,
        mixed~,
        dos=self.dos_names,
        extended~,
        literal_colon=self.literal_colon,
      )
  }
}

///|
/// Render a filesystem candidate. Appending a suffix before DOS escaping
/// changes which dot or space, if any, is at the end of the name.
pub fn NativePath::windows_name(
  self : NativePath,
  suffix~ : String = "",
) -> String raise ConversionError {
  text(self.with_suffix(suffix).render(mixed=false).0)
}

///|
fn NativePath::with_suffix(
  self : NativePath,
  suffix : String,
) -> NativePath raise ConversionError {
  if suffix.is_empty() {
    return self
  }
  if self.node != FileSystem ||
    self.key.has_suffix(b"/") ||
    suffix.contains_any(chars="/\\\u0000") {
    raise UnrepresentablePath("invalid native suffix")
  }
  let next = self.key + encode_text(suffix)
  check_native_path(next)
  { ..self, key: next, }
}

///|
pub fn NativePath::basename_bytes(self : NativePath) -> Int32 {
  self.key.length() - self.key.rev_find(b"/").unwrap_or(-1) - 1
}

///|
/// Return the name relative to the observed directory only when the mapped
/// name still lies underneath that directory in the selected case policy.
pub fn NativePath::relative_to(
  self : NativePath,
  cwd : String,
  suffix~ : String = "",
) -> String? raise ConversionError {
  let dir = check_absolute(encode_text(cwd), Windows, "windows_cwd", dots=true)
  self.relative_key(dir, suffix)
}

///|
/// Render the relative spelling using the already normalized working
/// directory of this context, without parsing that directory on every call.
pub fn Context::relative_name(
  self : Context,
  path : NativePath,
  suffix~ : String = "",
) -> String? raise ConversionError {
  guard self.windows_cwd is Some(dir) else { return None }
  path.relative_key(dir, suffix)
}

///|
fn NativePath::relative_key(
  self : NativePath,
  dir : Bytes,
  suffix : String,
) -> String? raise ConversionError {
  if self.node != FileSystem || !matches(self.key, dir, self.case) {
    return None
  }
  let leaf = child(self.with_suffix(suffix).key, dir.length())
  if leaf.is_empty() {
    return Some(".")
  }
  Some(
    text(
      render_native(
        leaf,
        mixed=false,
        dos=self.dos_names,
        extended=false,
        literal_colon=true,
      ).0,
    ),
  )
}

///|
fn Context::drive_path(self : Context, name : Bytes) -> NativePath {
  native(
    name,
    text_mode=self.drive_text_mode,
    dos_names=self.drive_dos_names,
    case=self.drive_case,
  )
}

///|
fn Context::map_posix(
  self : Context,
  key : Bytes,
  trailing : Bool,
) -> NativePath raise ConversionError {
  if key != self.prefix && is_below(key, self.prefix) {
    let tail = child(key, self.prefix.length())
    if !tail.is_empty() &&
      letter(tail[0]) &&
      (tail.length() == 1 || tail[1] == b'/') {
      let drive : Bytes = [upper(tail[0]), b':', b'/']
      return self.drive_path(terminated(joined(drive, tail[2:]), trailing))
    }
    if self.prefix != b"/" {
      raise InvalidDrivePrefix
    }
  }
  for m in self.forward {
    if matches(key, m.posix, m.case) {
      let mapped = joined(m.windows, child(key, m.posix.length()))
      let ending = trailing || (self.profile == Msys2 && key == b"/")
      return native(
        terminated(mapped, ending),
        case=m.case,
        text_mode=m.text_mode,
        dos_names=m.dos_names,
      )
    }
  }
  raise MissingContext(field="root or mount")
}

///|
fn Context::network(
  self : Context,
  path : Parsed,
  key : Bytes,
  absolute : Bool,
) -> NativePath raise ConversionError {
  let tail = key[2:]
  if tail.is_empty() {
    return native(b"//", node=Network)
  }
  let trailing = path.spelling.has_suffix(b"/")
  let directory = trailing ||
    path.spelling.has_suffix(b"/.") ||
    path.spelling.has_suffix(b"/..")
  if tail.find(b"/") is None {
    let suffix = directory && (!absolute || !self.server(tail))
    return native(terminated(key, suffix), node=Network)
  }
  self.drive_path(terminated(key, trailing))
}

///|
fn Context::forward_path(
  self : Context,
  s : BytesView,
  source : InputSyntax,
  absolute : Bool,
) -> NativePath raise ConversionError {
  if source == Posix && s.find(b"\\") is Some(_) {
    raise UnrepresentablePath("backslash in a POSIX filename")
  }
  let parsed = parse(s, source)
  if source == Windows {
    if parsed.spelling.has_prefix(b"//./") {
      raise UnsupportedNamespace("device")
    }
    let path = if absolute { self.absolute_windows(parsed) } else { parsed }
    match path.root {
      NetworkRoot => return self.network(path, clean(path), absolute)
      Drive(_) => {
        let key = clean(path)
        let name = terminated(key, s.has_suffix(b"/") || s.has_suffix(b"\\"))
        for m in self.reverse {
          if matches(key, m.windows, m.case) {
            return native(
              name,
              case=m.case,
              text_mode=m.text_mode,
              dos_names=m.dos_names,
            )
          }
        }
        return self.drive_path(name)
      }
      _ => return native(relative_key(path))
    }
  }
  let keep_relative = parsed.root is Relative && !absolute
  let path = if parsed.root is Relative {
    if keep_relative &&
      !(self.posix_cwd is Some(cwd) &&
      (is_below(cwd, b"/proc") || is_below(cwd, b"/dev"))) {
      return native(relative_key(parsed), literal_colon=true)
    }
    parse(joined(require_value(self.posix_cwd, "posix_cwd"), s), Posix)
  } else {
    parsed
  }
  let key = self.posix_key(path)
  if path.root is NetworkRoot {
    return self.network(path, key, absolute)
  }
  let node = self.classify(key)
  let trailing = path.spelling.has_suffix(b"/") &&
    !path.tail.is_empty() &&
    !(key == b"/" && path.tail.iter().all(b => b == b'/'))
  let directory = trailing ||
    path.spelling.has_suffix(b"/.") ||
    path.spelling.has_suffix(b"/..")
  if node != FileSystem {
    if directory && node is (Virtual(directory=false) | NullDevice) {
      raise NotDirectory
    }
    let name = if keep_relative &&
      node is Virtual(_) &&
      self.posix_cwd is Some(cwd) &&
      is_below(key, b"/proc") &&
      is_below(key, cwd) &&
      key != cwd {
      child(key, cwd.length()).to_owned()
    } else {
      key
    }
    return native(terminated(name, directory && !absolute), node~)
  }
  if keep_relative && self.posix_cwd is Some(cwd) && is_below(key, cwd) {
    return native(relative_key(parsed), literal_colon=true)
  }
  self.map_posix(key, trailing && !(absolute && key == self.prefix))
}

///|
fn relative_key(path : Parsed) -> Bytes {
  let pieces = components(path.tail).collect()
  terminated(assemble(path.root, pieces), path.spelling.has_suffix(b"/"))
}

///|
/// Resolve a name for an external filesystem adapter without doing any I/O.
pub fn Context::resolve(
  self : Context,
  path : BytesView,
  from~ : InputSyntax,
  absolute~ : Bool = true,
) -> NativePath raise ConversionError {
  check_native_path(path)
  self.forward_path(path, from, absolute)
}
