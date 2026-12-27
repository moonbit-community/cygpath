///|
priv enum Purpose {
  ConvertName
  ReadInput
  ReadMode
}

///|
fn Host::use_filesystem(
  self : Host,
  name : BytesView,
  from : @lib.InputSyntax,
) -> Bool {
  match self.access {
    Offline => false
    Installed(_) => true
    Local(_) =>
      from == Windows || !name.has_prefix(b"/") || name.has_prefix(b"//")
  }
}

///|
fn file_syntax(name : BytesView) -> @lib.InputSyntax {
  if name.find(b"\\") is Some(_) ||
    name is [b'a'..<=b'z' | b'A'..<=b'Z', b':', b'/', ..] {
    Windows
  } else {
    Posix
  }
}

///|
/// A directory cancelled by ".." may be a link or a non-directory. Check it
/// before dropping the component. Unchanged parents keep their POSIX spelling
/// so crossing a mount returns to the correct directory.
async fn Host::checked_parents(self : Host, name : BytesView) -> Bytes {
  if name.find(b"..") is None {
    return name.to_owned()
  }
  let mut path = name.to_owned()
  let mut start = 0
  let mut links = 0
  while start < path.length() {
    let end = path[start:]
      .find(b"/")
      .map(n => n + start)
      .unwrap_or(path.length())
    if path[start:end] == b".." && start > 1 {
      let prefix = path[:start - 1]
      let dir = self.context.resolve(prefix, from=Posix)
      match dir.node {
        Virtual(directory=false) | NullDevice => raise @lib.NotDirectory
        FileSystem => {
          if dir.basename_bytes() > 255 {
            raise @lib.NotDirectory
          }
          let native = dir.windows_name()
          match exists_as(native) {
            None => raise @lib.PathNotFound
            Some(Directory) => ()
            _ => raise @lib.NotDirectory
          }
          // An alias or junction anywhere above this component can change
          // the directory we return to. Keep the POSIX mount when the
          // actual native spelling agrees.
          let real = @fs.realpath(native)
          if !@path.Path(real).equal(@path.Path(native)) {
            links += 1
            if links > 10 {
              raise @lib.TooManyLinks
            }
            let target = self.context.windows_to_posix_bytes(real)
            path = target + path[start - 1:].to_owned()
            start = target.length() + 3
            continue
          }
        }
        _ => ()
      }
    }
    start = end + 1
  }
  path
}

///|
/// File input and conversion both prefer an exact directory entry over
/// executable suffixes. Mode queries never infer a missing .exe name.
async fn Host::candidate(
  self : Host,
  name : BytesView,
  from : @lib.InputSyntax,
  purpose : Purpose,
) -> (@lib.NativePath, String, String) {
  let raw = if from == Posix {
    self.checked_parents(name)
  } else {
    name.to_owned()
  }
  let path = self.context.resolve(raw, from~)
  let full = path.windows_name()
  if path.node != FileSystem {
    return (path, full, "")
  }
  let directory = full.has_suffix("\\") ||
    (from == Posix && name.has_suffix(b"/."))
  if directory {
    let lookup = if full.has_suffix(":\\") {
      full
    } else {
      full.trim_end(chars="\\").to_owned()
    }
    match exists_as(lookup) {
      Some(Directory) | None => return (path, full, "")
      _ => raise @lib.NotDirectory
    }
  }
  let count = path.basename_bytes()
  if count > 255 {
    raise @lib.PathTooLong
  }
  let exact = exists_as(full, follow=false)
  if exact is None &&
    exists_as(@path.Path(full).dirname().to_string()) is Some(Regular) {
    raise @lib.NotDirectory
  }
  if exact is Some(SymLink) && purpose is ReadMode {
    let target = @fs.realpath(full) catch {
      _ => raise unsupported("cannot resolve link target for -M")
    }
    let resolved = self.context.resolve(@utf8.encode(target), from=Windows)
    return (resolved, target, "")
  }
  if exact is None && count > 0 && count <= 251 {
    if !(purpose is ReadMode) {
      let exe = path.windows_name(suffix=".exe")
      if exists_as(exe) is Some(Regular) {
        return (path, exe, ".exe")
      }
    }
    let link = path.windows_name(suffix=".lnk")
    let kind = exists_as(link, follow=false)
    if kind is Some(Regular) {
      check_shortcut(link)
    }
    if kind is Some(SymLink) && exists_as(link) is Some(Regular) {
      if purpose is ReadMode {
        let target = @fs.realpath(link)
        return (
          self.context.resolve(@utf8.encode(target), from=Windows),
          target,
          "",
        )
      }
      return (path, link, ".lnk")
    }
  }
  (path, full, "")
}

///|
async fn Host::entity(
  self : Host,
  name : BytesView,
  from : @lib.InputSyntax,
  purpose : Purpose,
  absolute~ : Bool,
) -> String {
  let (path, full, suffix) = self.candidate(name, from, purpose)
  if purpose is ReadInput {
    match path.node {
      Virtual(directory=true) | Network => return ""
      Virtual(_) =>
        raise unsupported("reading a runtime virtual file requires Cygwin")
      NullDevice if path.key != b"/dev/null" =>
        raise unsupported("reading this device requires Cygwin")
      _ => ()
    }
    return full
  }
  if path.node != FileSystem {
    return full
  }
  if absolute {
    if full.has_suffix("\\") && !full.has_suffix(":\\") {
      return full[:full.length() - 1].to_owned()
    }
    return full
  }
  let directory = from == Posix &&
    (name == b".." || name.has_suffix(b"/.") || name.has_suffix(b"/.."))
  fn finish(s : String) -> String {
    if directory && !s.has_suffix("\\") {
      s + "\\"
    } else {
      s
    }
  }
  if name.has_prefix(b"/") ||
    name.has_prefix(b"\\") ||
    name.get(1) == Some(b':') {
    return finish(full)
  }
  match self.access {
    Local(cwd) | Installed(cwd) =>
      if path.relative_to(cwd, suffix~) is Some(relative) {
        let result = finish(relative)
        if result.length() < 260 {
          return result
        }
        return path.windows_name()
      }
    Offline => ()
  }
  finish(full)
}

///|
async fn Host::mode(
  self : Host,
  name : BytesView,
  from : @lib.InputSyntax,
) -> Bool {
  if name.is_empty() {
    raise @lib.PathNotFound
  }
  if self.use_filesystem(name, from) {
    let (path, full, _) = self.candidate(name, from, ReadMode)
    if path.node == FileSystem {
      // A native alias in a parent can leave the selected text mount,
      // including when the final leaf does not exist yet.
      let parent = @path.Path(full).dirname()
      let actual = Some(@fs.realpath(parent.to_string())) catch {
        @os_error.OsError(NotFound, ..) => None
        @os_error.OsError(NotDirectory, ..) => raise @lib.NotDirectory
        e => raise e
      }
      if actual is Some(dir) && !parent.equal(@path.Path(dir)) {
        let leaf = @path.Path(full).basename().to_owned()
        let physical = @path.Path(dir).join(@path.Path(leaf)).to_string()
        return self.context.resolve(@utf8.encode(physical), from=Windows).text_mode
      }
    }
    return path.text_mode
  }
  if name == self.context.drive_prefix() {
    return false
  }
  let path = Some(self.context.resolve(name, from~, absolute=false)) catch {
    @lib.MissingContext(field="root or mount") => None
    e => raise e
  }
  if path is Some(p) && p.node != FileSystem {
    return false
  }
  raise fail_cli(
    "installation context: -M requires a selected Cygwin installation",
  )
}

///|
priv enum OpenResult {
  Absent
  Directory
  Open(@fs.File)
}

///|
async fn open_read(path : String) -> OpenResult {
  let file = @fs.open(path, mode=ReadOnly) catch {
    @os_error.OsError(NotFound, ..) => return Absent
    @os_error.OsError(AccessDenied, ..) => {
      if exists_as(path) is Some(Directory) {
        return Directory
      }
      raise fail_cli("Permission denied")
    }
    @os_error.OsError(NotDirectory, ..) => raise fail_cli("Not a directory")
    _ => raise fail_cli("cannot open \{path.escape()}")
  }
  if file.kind() == Directory {
    file.close()
    return Directory
  }
  Open(file)
}

///|
async fn Host::open_input(self : Host, path : String) -> @fs.File? {
  let bytes = @utf8.encode(path)
  let source = file_syntax(bytes)
  let mapped = self.use_filesystem(bytes, source)
  let actual = if mapped {
    self.entity(bytes, source, ReadInput, absolute=true) catch {
      @lib.ConversionError::_ as e => {
        if errno(e) is Some(reason) {
          raise fail_cli(reason)
        }
        raise e
      }
      e => raise e
    }
  } else {
    path
  }
  if mapped && actual.is_empty() {
    return None
  }
  if actual.is_empty() {
    raise fail_cli("No such file or directory")
  }
  let (file, filename) = match open_read(actual) {
    Directory => return None
    Open(f) => (f, actual)
    Absent => {
      let exe = actual + ".exe"
      if !mapped && exists_as(exe) is Some(Regular) && open_read(exe) is Open(f) {
        (f, exe)
      } else {
        if windows &&
          !mapped &&
          exists_as(actual + ".lnk", follow=false) is Some(Regular) {
          check_shortcut(actual + ".lnk")
        }
        raise fail_cli("No such file or directory")
      }
    }
  }
  errdefer file.close()
  if windows && file.kind() == Regular {
    inspect_input(file, filename)
  }
  Some(file)
}
