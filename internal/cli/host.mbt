///|
let windows : Bool = @path.sep == '\\'

///|
priv enum Access {
  Offline
  Local
  Installed(@lib.Profile, String)
}

///|
priv struct Host {
  context : @lib.Context
  access : Access
  files : FileProbes
}

///|
fn Host::new(context : @lib.Context, access : Access) -> Host {
  { context, access, files: FileProbes::new(), }
}

///|
async fn open_host(config : Config) -> Host {
  if config.offline() || !windows {
    return Host::new(config.snapshot(), Offline)
  }
  guard @env.current_dir() is Some(cwd) else {
    raise fail_cli("cannot obtain Windows working directory")
  }
  let nt_null = Some(@fs.kind("\\\\.\\GLOBALROOT\\Device\\Null") != Directory) catch {
    @os_error.OsError(NotFound, ..) => Some(false)
    _ => None
  }
  if @env.get_env_var("CYGPATH_ROOT") is Some(dir) && !dir.is_empty() {
    let profile = config.profile()
    let ctx = installation(dir, profile, cwd, nt_null~)
    return Host::new(ctx, Installed(profile, dir))
  }
  let context = config.snapshot(windows_cwd=cwd, nt_null?).with_native_cwd(cwd)
  Host::new(context, Local)
}

///|
priv enum Probe {
  Found(@fs.FileKind)
  MissingLeaf
  CheckParent
}

///|
/// Windows distinguishes a missing final component (ERROR_FILE_NOT_FOUND)
/// from an absent or invalid path. Other hosts can use ENOENT for both.
async fn inspect_kind(path : String, follow~ : Bool) -> Probe {
  Found(@fs.kind(path, follow_symlink=follow)) catch {
    @os_error.OsError(NotFound, raw_code=2, ..) if windows => MissingLeaf
    @os_error.OsError(NotFound, ..) => CheckParent
    @os_error.OsError(NotDirectory, ..) => raise @lib.NotDirectory
    @os_error.OsError(AccessDenied, ..) => raise fail_cli("Permission denied")
    _ => raise fail_cli("cannot inspect \{path.escape()}")
  }
}

///|
async fn exists_as(path : String, follow~ : Bool = true) -> @fs.FileKind? {
  match inspect_kind(path, follow~) {
    Found(kind) => Some(kind)
    MissingLeaf | CheckParent => None
  }
}

///|
async fn system_root() -> String {
  @fs.realpath("\\\\.\\GLOBALROOT\\SystemRoot") catch {
    _ => raise unsupported("cannot resolve the Windows system root")
  }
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
