///|
priv enum Purpose {
  ConvertName(absolute~ : Bool)
  ReadInput
  ReadMode
}

///|
#derive(Eq, Hash)
priv enum Spelling {
  ShortName(String)
  LongName(String)
  NetworkDatabase(String)
}

///|
/// Metadata lives for one argument list or one read. Opening files and
/// inspecting leaf entries for mode queries always use the live filesystem.
priv struct FileProbes {
  kinds : Map[String, Probe]
  spellings : Map[Spelling, String]
  mut mode_parent : (String, String)?
  mut absent : String?
  mut parent : String
  mut probes : Int32
  mut siblings : DirectoryNames?
  mut misses_only : Bool
}

///|
fn FileProbes::new() -> FileProbes {
  {
    kinds: {},
    spellings: {},
    mode_parent: None,
    absent: None,
    parent: "",
    probes: 0,
    siblings: None,
    misses_only: true,
  }
}

///|
fn FileProbes::reset(self : FileProbes) -> Unit {
  self.absent = None
  self.probes = 0
  self.siblings = None
  self.misses_only = true
  self.kinds.clear()
  self.spellings.clear()
  self.mode_parent = None
}

///|
fn FileProbes::remember(
  self : FileProbes,
  key : Spelling,
  result : String,
) -> Unit {
  if self.spellings.length() < 128 && result.length() <= 512 {
    self.spellings[key] = result
  }
}

///|
async fn FileProbes::kind(
  self : FileProbes,
  path : String,
  purpose : Purpose,
  follow~ : Bool = false,
) -> Probe {
  match purpose {
    ConvertName(_) => self.cached_kind(path, follow~)
    ReadInput | ReadMode => inspect_kind(path, follow~)
  }
}

///|
async fn FileProbes::cached_kind(
  self : FileProbes,
  path : String,
  follow~ : Bool = false,
) -> Probe {
  if self.kinds.get(path) is Some(kind) {
    return kind
  }
  let kind = inspect_kind(path, follow=false)
  if !(kind is MissingLeaf) {
    self.misses_only = false
  }
  if kind is Found(SymLink) {
    return if follow { inspect_kind(path, follow=true) } else { kind }
  }
  if self.kinds.length() < 256 && path.length() <= 512 {
    self.kinds[path] = kind
  }
  kind
}

///|
/// An explicit executable or shortcut extension stops the executable
/// search. Other extensions, including .cmd and .dll, may still take .exe.
fn may_append_exe(name : String) -> Bool {
  if name.length() < 4 || name[name.length() - 4] != '.' {
    return true
  }
  !(name[name.length() - 3:].to_upper() is ("EXE" | "LNK"))
}

///|
/// Name conversion keeps the spelling of a dangling file symlink. Opening
/// an input file requires a real regular file, even when it has a suffix.
async fn FileProbes::executable(
  self : FileProbes,
  exe : String,
  purpose : Purpose,
) -> Bool {
  guard purpose is ConvertName(_) else {
    return exists_as(exe) is Some(Regular)
  }
  // DirectoryEntry.is_dir excludes directory symlinks. Check the actual
  // type before attaching a suffix, even for entries in a directory scan.
  match self.kind(exe, purpose) {
    Found(Regular) => true
    Found(SymLink) => exists_as(exe) is (None | Some(Regular))
    _ => false
  }
}

///|
fn Host::use_filesystem(
  self : Host,
  name : BytesView,
  from : @lib.InputSyntax,
) -> Bool {
  match self.access {
    Offline => false
    Installed(_, _) => true
    Local => from == Windows || !name.has_prefix(b"/") || name.has_prefix(b"//")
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
      let dir = self.context.resolve(prefix, from=Posix) catch {
        @lib.UnsupportedNamespace(_) => {
          // Some virtual directories can be crossed without displaying
          // their runtime-dependent name. Validate the traversal as a unit.
          ignore(self.context.resolve(path[:end], from=Posix))
          start = end + 1
          continue
        }
        e => raise e
      }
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
priv struct Lookup {
  name : BytesView
  from : @lib.InputSyntax
  path : @lib.NativePath
}

///|
async fn Host::lookup(
  self : Host,
  name : BytesView,
  from : @lib.InputSyntax,
) -> Lookup {
  let path = if from == Posix && name.find(b"..") is Some(_) {
    self.context.resolve(self.checked_parents(name), from~)
  } else {
    self.context.resolve(name, from~)
  }
  { name, from, path, }
}

///|
/// File input and conversion both prefer an exact directory entry over
/// executable suffixes. Mode queries never infer a missing .exe name.
async fn Host::candidate(
  self : Host,
  lookup : Lookup,
  purpose : Purpose,
) -> (@lib.NativePath, String, String) {
  let { name, from, path, } = lookup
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
      Some(Directory) if purpose is ConvertName(absolute=true) =>
        return (path, lookup, "")
      Some(Directory) | None => return (path, full, "")
      _ => raise @lib.NotDirectory
    }
  }
  let count = path.basename_bytes()
  if count > 255 {
    raise @lib.PathTooLong
  }
  if purpose is ConvertName(_) &&
    from == Posix &&
    self.access is Installed(Cygwin, root) &&
    name
    is (b"/etc/hosts" | b"/etc/networks" | b"/etc/services" | b"/etc/protocol") {
    let key = NetworkDatabase(full)
    if self.files.spellings.get(key) is Some(target) {
      return (path, target, "")
    }
    if system_etc_link(root, full, @utf8.decode(name[5:])) is Some(target) {
      self.files.remember(key, target)
      return (path, target, "")
    }
  }
  if purpose is ConvertName(_) &&
    (
      (self.files.absent is Some(prefix) && full.has_prefix(prefix)) ||
      self.files.unchanged(full, plain=!path.dos_names)
    ) {
    return (path, full, "")
  }
  let exact = self.files.kind(full, purpose)
  if exact is CheckParent {
    let parent = @path.Path(full).dirname().to_string()
    match self.files.kind(parent, purpose, follow=true) {
      Found(Regular) => raise @lib.NotDirectory
      MissingLeaf | CheckParent => {
        // No executable or shortcut can exist below an absent parent.
        if purpose is ConvertName(_) && !parent.is_empty() {
          self.files.absent = Some(parent + "\\")
        }
        return (path, full, "")
      }
      _ => ()
    }
  }
  if exact is Found(SymLink) && purpose is ReadMode {
    let target = @fs.realpath(full) catch {
      _ => raise unsupported("cannot resolve link target for -M")
    }
    let resolved = self.context.resolve(@utf8.encode(target), from=Windows)
    return (resolved, target, "")
  }
  if exact is (MissingLeaf | CheckParent) && count > 0 && count <= 251 {
    fn suffixed(extension : String) -> String raise @lib.ConversionError {
      // Extended paths and DOS edge escapes depend on the final character.
      if full.length() < 256 && !path.dos_names {
        full + extension
      } else {
        path.windows_name(suffix=extension)
      }
    }
    if !(purpose is ReadMode) && may_append_exe(full) {
      let exe = suffixed(".exe")
      if self.files.executable(exe, purpose) {
        return (path, exe, ".exe")
      }
    }
    let link = suffixed(".lnk")
    let kind = self.files.kind(link, purpose)
    if kind is Found(Regular) {
      check_shortcut(link)
    }
    if kind is Found(SymLink) && exists_as(link) is Some(Regular) {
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
  lookup : Lookup,
  purpose : Purpose,
) -> String {
  let { name, from, path, } = lookup
  if path.node is Virtual(directory=true) &&
    purpose is ConvertName(absolute=false) {
    // Host lookup uses absolute paths. Virtual directories have no file
    // to probe, so keep the lexical converter's directory terminator.
    return self.context.resolve(name, from~, absolute=false).windows_name()
  }
  let (path, full, suffix) = self.candidate(lookup, purpose)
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
  // The installed converter replaces the NT device name with its DOS
  // spelling before extending paths, joining lists or encoding the result.
  if path.node == NullDevice {
    return "\\\\.\\NUL"
  }
  if path.node != FileSystem || purpose is ConvertName(absolute=true) {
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
  if self.context.relative_name(path, suffix~) is Some(relative) {
    let result = finish(relative)
    if result.length() < 260 {
      return result
    }
    return full
  }
  finish(full)
}

///|
async fn FileProbes::mode_directory(
  self : FileProbes,
  parent : String,
) -> String? {
  if self.mode_parent is Some((key, actual)) && parent == key {
    return Some(actual)
  }
  let actual = @fs.realpath(parent) catch {
    @os_error.OsError(NotFound, ..) => return None
    @os_error.OsError(NotDirectory, ..) => raise @lib.NotDirectory
    e => raise e
  }
  if exists_as(parent, follow=false) is Some(Directory) {
    self.mode_parent = Some((parent, actual))
  }
  Some(actual)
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
    let (path, full, _) = self.candidate(self.lookup(name, from), ReadMode)
    if path.node == FileSystem {
      // A native alias in a parent can leave the selected text mount,
      // including when the final leaf does not exist yet.
      let parent = @path.Path(full).dirname()
      let actual = self.files.mode_directory(parent.to_string())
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
    self.entity(self.lookup(bytes, source), ReadInput) catch {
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
      if !mapped &&
        may_append_exe(actual) &&
        exists_as(exe) is Some(Regular) &&
        open_read(exe) is Open(f) {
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
