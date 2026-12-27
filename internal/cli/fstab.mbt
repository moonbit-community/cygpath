///|
priv struct Flags {
  case : @lib.MountCase
  text : Bool
  dos : Bool
}

///|
priv struct Table {
  profile : @lib.Profile
  rows : Array[@lib.Mount]
  mut prefix : Bytes
  mut drive : Flags
}

///|
const MountLimit = 64

///|
fn Table::new(
  root : String,
  profile : @lib.Profile,
) -> Table raise @lib.ConversionError {
  let base = @lib.Mount::new("/", root, system=true)
  {
    profile,
    rows: [base],
    prefix: b"/cygdrive",
    drive: { case: WindowsInsensitive, text: false, dos: false, },
  }
}

///|
fn Table::context(
  self : Table,
  nt_null? : Bool,
) -> @lib.Context raise @lib.ConversionError {
  @lib.Context::new(
    profile=self.profile,
    mounts=self.rows,
    drive_prefix_bytes=self.prefix,
    drive_case=self.drive.case,
    drive_text_mode=self.drive.text,
    drive_dos_names=self.drive.dos,
    nt_null?,
  )
}

///|
fn Table::automatic(self : Table) -> Unit raise @lib.ConversionError {
  let extras : Array[(Bytes, Bytes)] = if self.profile == Cygwin {
    [(b"/usr/bin", b"bin"), (b"/usr/lib", b"lib")]
  } else {
    [(b"/bin", b"usr/bin")]
  }
  for (name, tail) in extras {
    if self.rows.length() == MountLimit {
      break
    }
    if self.rows.any(row => row.posix == name && row.system == Some(true)) {
      continue
    }
    let root = self.rows[0].windows
    let path = root + (if root.has_suffix(b"/") { b"" } else { b"/" }) + tail
    self.rows.push(@lib.Mount::from_bytes(name, path, system=true))
  }
}

///|
/// Split fields before unescaping. Bytes in a comment do not need a locale.
fn fields(line : BytesView) -> Array[Bytes] {
  let result = []
  let mut i = 0
  while i < line.length() && result.length() < 4 {
    if whitespace(line[i]) {
      i += 1
      continue
    }
    if line[i] == b'#' {
      break
    }
    let field = @buffer.Buffer()
    while i < line.length() && !whitespace(line[i]) {
      if line[i] == b'\\' {
        match line[i + 1:i + 4] {
          b"040" => {
            field.write_byte(b' ')
            i += 4
            continue
          }
          b"011" => {
            field.write_byte(b'\t')
            i += 4
            continue
          }
          b"134" => {
            field.write_byte(b'\\')
            i += 4
            continue
          }
          _ => ()
        }
      }
      field.write_byte(line[i])
      i += 1
    }
    result.push(field.to_bytes())
  }
  result
}

///|
async fn temporary_dir() -> Bytes {
  for key in ["TMP", "TEMP", "USERPROFILE"] {
    if @env.get_env_var(key) is Some(value) &&
      !value.is_empty() &&
      value.length() <= 260 {
      let path = @path.Path(value).resolve().to_string()
      if path.length() > 260 {
        raise fail_cli("installation context: temporary directory too long")
      }
      return @utf8.encode(path)
    }
  }
  @utf8.encode(system_root())
}

///|
/// Return false only when inserting a new valid row would exceed capacity.
/// Existing slots can still be updated when loading the next file.
async fn Table::insert(self : Table, line : BytesView, system~ : Bool) -> Bool {
  let cols = fields(line)
  let two = cols.length() == 2 && self.profile == Msys2
  if cols.length() < 3 && !two {
    return true
  }
  let kind = cols.get(2).unwrap_or(b"ntfs")
  let mut source = cols[0]
  let mut target = cols[1]
  let options = @utf8.decode(cols.get(3).unwrap_or(b"")) catch {
    _ => return true
  }
  let mut flags : Flags = {
    case: if two || kind == b"cygdrive" {
      WindowsInsensitive
    } else {
      Sensitive
    },
    text: false,
    dos: false,
  }
  let mut bind = false
  let mut replace = false
  let mut global = two || system
  let mut explicit = false
  for option in options.split(",") {
    match option {
      "binary" | "text" => {
        flags = { ..flags, text: option == "text", }
        explicit = true
      }
      "dos" => {
        flags = { ..flags, dos: true, }
        explicit = true
      }
      "posix=0" | "posix=1" => {
        flags = {
          ..flags,
          case: if option == "posix=0" {
            WindowsInsensitive
          } else {
            Sensitive
          },
        }
        explicit = true
      }
      "user" => global = false
      "nouser" | "system" => global = system
      "override" => replace = true
      "bind" => bind = true
      ""
      | "defaults"
      | "auto"
      | "noauto"
      | "acl"
      | "noacl"
      | "exec"
      | "cygexec"
      | "notexec"
      | "nosuid"
      | "sparse"
      | "ihash"
      | "nfs"
      | "managed" => ()
      _ => return true
    }
  }
  if kind == b"cygdrive" {
    let checked = @lib.Context::new(
      profile=self.profile,
      drive_prefix_bytes=target,
    )
    self.prefix = checked.drive_prefix()
    self.drive = flags
    return true
  }
  if !target.has_prefix(b"/") {
    return true
  }
  if target.find(b"/.") is Some(_) {
    let host = Host::{
      context: self.context(),
      access: Offline,
      files: FileProbes::new(),
    }
    let original = host.checked_parents(target)
    target = host.context.convert_bytes(original, from=Posix, to=Posix)
  }
  if bind {
    let base = self.context().bind_source(source)
    source = base.key
    if !explicit {
      flags = { case: base.case, text: base.text_mode, dos: base.dos_names, }
    }
  }
  if kind == b"usertemp" {
    source = temporary_dir()
  }
  let row = @lib.Mount::from_bytes(
    target,
    source,
    case=flags.case,
    text_mode=flags.text,
    dos_names=flags.dos,
    system=global,
  )
  if row.posix == b"/" && !(replace && global) {
    return true
  }
  for i, prev in self.rows {
    if prev.posix != row.posix {
      continue
    }
    if prev.system == row.system {
      self.rows[i] = row
      return true
    }
    if !global && prev.system == Some(true) {
      return true
    }
  }
  if self.rows.length() == MountLimit {
    return false
  }
  self.rows.push(row)
  true
}

///|
async fn Table::load(self : Table, file : String, system~ : Bool) -> Unit {
  guard open_read(file) is Open(reader) else { return }
  defer reader.close()
  let line = @buffer.Buffer()
  while reader.read() is Some(data) {
    for byte in data {
      if byte != b'\n' {
        if line.length() >= 32768 {
          raise fail_cli("installation context: oversized fstab record")
        }
        line.write_byte(byte)
        continue
      }
      let ok = self.insert(line.to_bytes(), system~) catch {
        @lib.ConversionError::_ => true
        e => raise e
      }
      if !ok {
        return
      }
      line.reset()
    }
  }
  if !line.is_empty() {
    ignore(self.insert(line.to_bytes(), system~)) catch {
      @lib.ConversionError::_ => ()
      e => raise e
    }
  }
}

///|
async fn installation(
  root : String,
  profile : @lib.Profile,
  cwd : String,
  nt_null~ : Bool?,
) -> @lib.Context {
  let table = Table::new(root, profile)
  let dll = if profile == Cygwin {
    "/bin/cygwin1.dll"
  } else {
    "/usr/bin/msys-2.0.dll"
  }
  if exists_as(root + dll) != Some(Regular) {
    raise fail_cli(
      "installation context: selected runtime DLL not found under CYGPATH_ROOT",
    )
  }
  let fstab = root + "/etc/fstab"
  table.load(fstab, system=true)
  table.automatic()
  if @env.get_env_var("CYGPATH_USER") is Some(user) && !user.is_empty() {
    if user is ("." | "..") ||
      user.contains_any(chars="/\\:") ||
      user.has_suffix(" ") ||
      user.has_suffix(".") {
      raise fail_cli("installation context: CYGPATH_USER must be one filename")
    }
    table.load(fstab + ".d/" + user, system=false)
  }
  table.context(nt_null?).with_native_cwd(cwd)
}
