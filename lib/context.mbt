///|
/// A reusable snapshot. Host discovery belongs to the caller.
struct Context {
  profile : Profile
  prefix : Bytes
  forward : Array[Mount]
  reverse : Array[Mount]
  posix_cwd : Bytes?
  windows_cwd : Bytes?
  drive_text_mode : Bool
  drive_dos_names : Bool
  drive_case : MountCase
  nt_null : Bool?
  servers : Map[String, Bool]
}

///|
fn drive_subtree(path : BytesView, prefix : BytesView) -> Bool {
  if prefix != b"/" {
    return is_below(path, prefix)
  }
  path.length() >= 2 &&
  letter(path[1]) &&
  (path.length() == 2 || path[2] == b'/')
}

///|
/// Construct a conversion context. Only the profile's drive prefix has a
/// default. The optional drive cwd table is checked for consistency, while
/// drive-relative requests follow cygpath's drive-root convention.
pub fn Context::new(
  profile~ : Profile = Cygwin,
  root? : String,
  drive_prefix? : String,
  drive_prefix_bytes? : Bytes,
  mounts~ : Array[Mount] = [],
  posix_cwd? : String,
  windows_cwd? : String,
  drive_cwds~ : Map[String, String] = {},
  drive_text_mode~ : Bool = false,
  drive_dos_names~ : Bool = false,
  drive_case~ : MountCase = Sensitive,
  nt_null? : Bool,
) -> Context raise ConversionError {
  let selected = match (drive_prefix, drive_prefix_bytes) {
    (None, None) => if profile == Cygwin { b"/cygdrive" } else { b"/" }
    (Some(v), None) => encode_text(v)
    (None, Some(v)) => v
    _ => raise InvalidContext(field="drive_prefix", reason="two drive prefixes")
  }
  let prefix = check_absolute(selected, Posix, "drive_prefix")
  if reserved_mount(prefix) {
    raise InvalidContext(field="drive_prefix", reason="reserved namespace")
  }
  let entries = mounts.copy()
  if root is Some(path) {
    entries.push(Mount::new("/", path))
  }
  let names : Map[Bytes, Int32] = Map([])
  for m in entries {
    let slot = match m.system {
      None => 3
      Some(false) => 1
      Some(true) => 2
    }
    let used = names.get(m.posix).unwrap_or(0)
    if (used & slot) != 0 {
      raise InvalidContext(
        field="mounts",
        reason="duplicate mount \{quoted(m.posix)}",
      )
    }
    if m.system is None && drive_subtree(m.posix, prefix) {
      raise InvalidContext(
        field="mounts",
        reason="reserved mount \{quoted(m.posix)}",
      )
    }
    names[m.posix] = used | slot
  }
  let pcwd = if posix_cwd is Some(v) {
    Some(check_absolute(encode_text(v), Posix, "posix_cwd", dots=true))
  } else {
    None
  }
  let wcwd = if windows_cwd is Some(v) {
    Some(check_absolute(encode_text(v), Windows, "windows_cwd", dots=true))
  } else {
    None
  }
  let seen : Map[Byte, Bool] = Map([])
  for k, v in drive_cwds {
    let key = encode_text(k)
    let dir = check_absolute(encode_text(v), Windows, "drive_cwds", dots=true)
    if key.length() != 1 ||
      !letter(key[0]) ||
      upper(key[0]) != dir[0] ||
      seen.contains(dir[0]) {
      raise InvalidContext(
        field="drive_cwds",
        reason="expected unique matching drive letters",
      )
    }
    seen[dir[0]] = true
  }
  {
    profile,
    prefix,
    forward: ordered(entries, profile, reverse=false),
    reverse: ordered(entries, profile, reverse=true),
    posix_cwd: pcwd,
    windows_cwd: wcwd,
    drive_text_mode,
    drive_dos_names,
    drive_case,
    nt_null,
    servers: {},
  }
}

///|
/// Record a host observation in a new snapshot.
pub fn Context::with_network_server(
  self : Context,
  server : String,
  present~ : Bool,
) -> Context {
  let servers = self.servers.copy()
  servers[server.to_lower()] = present
  { ..self, servers, }
}

///|
fn Context::server(
  self : Context,
  name : BytesView,
) -> Bool raise ConversionError {
  let key = text(name)
  guard self.servers.get(key.to_lower()) is Some(present) else {
    raise NetworkServerLookup(key)
  }
  present
}

///|
fn Context::drive(self : Context) -> Byte raise ConversionError {
  guard self.windows_cwd is Some(cwd) && has_drive(cwd) else {
    raise MissingContext(field="windows_cwd drive")
  }
  cwd[0]
}

///|
/// The normalized POSIX directory for drive mappings.
pub fn Context::drive_prefix(self : Context) -> Bytes {
  self.prefix
}

///|
/// Resolve a bind source against the mounts visible at declaration time.
/// Native dot traversal follows selection of the original source mount.
pub fn Context::bind_source(
  self : Context,
  source : BytesView,
) -> NativePath raise ConversionError {
  if !source.has_prefix(b"/") || source.find(b"\x00") is Some(_) {
    raise InvalidContext(field="bind", reason="absolute source required")
  }
  let entry = if source.has_prefix(b"//") {
    self.drive_path(source.to_owned())
  } else {
    self.map_posix(source.to_owned(), false)
  }
  let key = check_absolute(entry.key, Windows, "bind", dots=true)
  { ..entry, key, }
}
