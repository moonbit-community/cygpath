///|
let windows : Bool = @path.sep == '\\'

///|
priv enum Access {
  Offline
  Local(String)
  Installed(String)
}

///|
priv struct Host {
  context : @lib.Context
  access : Access
}

///|
async fn open_host(config : Config) -> Host {
  if config.offline() || !windows {
    return { context: config.snapshot(), access: Offline, }
  }
  guard @env.current_dir() is Some(cwd) else {
    raise fail_cli("cannot obtain Windows working directory")
  }
  let nt_null = Some(@fs.kind("\\\\.\\GLOBALROOT\\Device\\Null") != Directory) catch {
    @os_error.OsError(NotFound, ..) => Some(false)
    _ => None
  }
  if @env.get_env_var("CYGPATH_ROOT") is Some(dir) && !dir.is_empty() {
    let ctx = installation(dir, config.profile(), cwd, nt_null~)
    return { context: ctx, access: Installed(cwd), }
  }
  let context = config.snapshot(windows_cwd=cwd, nt_null?).with_native_cwd(cwd)
  { context, access: Local(cwd), }
}

///|
async fn exists_as(path : String, follow~ : Bool = true) -> @fs.FileKind? {
  Some(@fs.kind(path, follow_symlink=follow)) catch {
    @os_error.OsError(NotFound, ..) => None
    @os_error.OsError(NotDirectory, ..) => raise @lib.NotDirectory
    @os_error.OsError(AccessDenied, ..) => raise fail_cli("Permission denied")
    _ => raise fail_cli("cannot inspect \{path.escape()}")
  }
}

///|
async fn system_root() -> String {
  @fs.realpath("\\\\.\\GLOBALROOT\\SystemRoot") catch {
    _ => raise unsupported("cannot resolve the Windows system root")
  }
}

///|
async fn DirectoryRequest::lookup(
  self : DirectoryRequest,
  to : @lib.OutputFormat,
) -> String? {
  let id = self.id()
  if id > 65535 {
    return None
  }
  let subdir = match id & 255 {
    1 | 3 | 4 | 10 | 12 | 15 | 17 | 18 | 49 | 50..<=52 | 60 | 61 | 63..<=255 =>
      return None
    0x24 => ""
    // GetSystemDirectory and the fixed Shell folder report different case.
    0x25 if self is Fixed(_) && to != Posix => "\\system32"
    0x25 => "\\System32"
    0x29 => "\\SysWOW64"
    0x14 => "\\Fonts"
    0x38 => "\\resources"
    _ => raise unsupported("shell folder lookup requires Windows Shell APIs")
  }
  if !windows {
    raise unsupported("system-directory lookup requires a Windows host")
  }
  let dir = system_root() + subdir
  if exists_as(dir) is Some(Directory) {
    return Some(dir)
  }
  if (id & 0xc000) != 0 {
    raise unsupported(
      "creating or locating missing folders requires the Windows Shell",
    )
  }
  None
}

///|
async fn Host::observe_server(self : Host, server : String) -> Host {
  let addr = server.before("@").unwrap_or(server[:])
  if self.access is Offline ||
    addr.to_lower() is ("tsclient" | "wsl$") ||
    addr.is_empty() {
    raise @lib.NetworkServerLookup(server)
  }
  ignore(@socket.Addr::resolve(addr, port=0)) catch {
    _ => raise @lib.NetworkServerLookup(server)
  }
  { ..self, context: self.context.with_network_server(server, present=true), }
}

///|
fn short_shape(part : StringView) -> Bool {
  if part.is_empty() || part is ("." | "..") {
    return true
  }
  let (stem, ext) = part.split_once(".").unwrap_or((part, ""[:]))
  !stem.is_empty() &&
  stem.length() <= 8 &&
  ext.length() <= 3 &&
  !ext.contains(".")
}

///|
fn simple_dos(part : StringView) -> Bool {
  short_shape(part) &&
  (
    part is ("." | "..") ||
    (
      !part.has_suffix(".") &&
      part.all(c => {
        c is ('A'..<='Z' | 'a'..<='z' | '0'..<='9') ||
        "$%'-_@~!#(){}^&.".contains_char(c)
      })
    )
  )
}

///|
async fn spell_name(name : String, short~ : Bool) -> String {
  if name is ("" | "." | "..") {
    return name
  }
  let drive = name.length() >= 2 && name[1] == ':'
  let components = if drive { name[2:] } else { name[:] }
  if !short &&
    components.split("\\").all(p => !short_shape(p) || p is ("" | "." | "..")) {
    return name
  }
  if !windows {
    let kind = if short { "short" } else { "long" }
    raise fail_cli(
      "unsupported-capability: \{kind}-name lookup requires a Windows host",
    )
  }
  if exists_as(name) is None {
    if short {
      raise fail_cli("cannot create short name of \{name}", status=2)
    }
    return name
  }
  if short {
    if components.split("\\").all(simple_dos) {
      return name
    }
    raise unsupported("stored alternate names require Windows filesystem APIs")
  }
  let out = StringBuilder()
  if drive {
    out.write_stringview(name[:2])
  }
  let mut end = if drive { 2 } else { 0 }
  for i, part in components.split("\\") {
    if i != 0 {
      out.write_char('\\')
      end += 1
    }
    end += part.length()
    if part is ("" | "." | "..") || !short_shape(part) {
      out.write_stringview(part)
      continue
    }
    let prefix = name[:end].to_owned()
    if exists_as(prefix, follow=false) is Some(SymLink) {
      let parent = @path.Path(prefix).dirname()
      let names = @fs.readdir(parent.to_string(), include_hidden=true)
      guard names
        .iter()
        .find_first(v => v.to_lower() == part.to_lower().to_owned())
        is Some(stored) else {
        raise unsupported("ambiguous link alias")
      }
      out.write_stringview(stored)
    } else {
      let stored = @fs.realpath(prefix) catch { _ => return name }
      out.write_stringview(@path.Path(stored).basename())
    }
  }
  out.to_string()
}

///|
async fn lookup_spelling(bytes : Bytes, short~ : Bool, list~ : Bool) -> Bytes {
  let raw = @utf8.decode(bytes, ignore_bom=false) catch {
    _ => {
      let mode = if short { "short" } else { "long" }
      raise unsupported("\{mode}-name input is invalid in the UTF-8 locale")
    }
  }
  if !list {
    return @utf8.encode(spell_name(raw, short~))
  }
  let names = []
  for item in raw.split(";") {
    names.push(spell_name(item.to_owned(), short~))
  }
  @utf8.encode(names.join(";"))
}
