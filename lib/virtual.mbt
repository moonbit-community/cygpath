///|
fn numbered(name : BytesView, first : Int32, last : Int32) -> Bool {
  if name.is_empty() ||
    name.length() > 3 ||
    (name[0] == b'0' && name.length() > 1) {
    return false
  }
  let mut n = 0
  for b in name {
    if b < b'0' || b > b'9' {
      return false
    }
    n = n * 10 + b.to_int() - 48
  }
  first <= n && n <= last
}

///|
fn is_device(name : BytesView) -> Bool {
  match name {
    b"tty"
    | b"ptmx"
    | b"null"
    | b"zero"
    | b"full"
    | b"random"
    | b"urandom"
    | b"windows"
    | b"mixer"
    | b"dsp"
    | b"clipboard"
    | b"disk"
    | b"stdin"
    | b"stdout"
    | b"stderr"
    | b"fd"
    | b"console"
    | b"conin"
    | b"conout"
    | b"port" => true
    [.. b"ttyS", .. n]
    | [.. b"cons", .. n]
    | [.. b"pty", .. n]
    | [.. b"st", .. n]
    | [.. b"nst", .. n] => numbered(n, 0, 127)
    [.. b"com", .. n] => numbered(n, 1, 16)
    [.. b"fd", .. n] | [.. b"sr", .. n] | [.. b"scd", .. n] =>
      numbered(n, 0, 15)
    [.. b"sd", b'a'..<=b'z' as first, .. tail] => {
      let part = match tail {
        [b'a'..<=b'z' as second, .. part] => {
          if first > b'd' || (first == b'd' && second > b'x') {
            return false
          }
          part
        }
        _ => tail
      }
      part.is_empty() || numbered(part, 1, 63)
    }
    _ => false
  }
}

///|
fn reserved_mount(path : BytesView) -> Bool {
  if is_below(path, b"/proc") {
    return true
  }
  if path.strip_prefix(b"/dev/") is Some(tail) {
    let name = tail[:tail.find(b"/").unwrap_or(tail.length())]
    return is_device(name)
  }
  false
}

///|
fn proc_node(tail : BytesView) -> Node raise ConversionError {
  match tail {
    b"" | b"net" | b"sysvipc" | b"registry" | b"registry32" | b"registry64" =>
      Virtual(directory=true)
    b"codesets"
    | b"cpuinfo"
    | b"devices"
    | b"filesystems"
    | b"loadavg"
    | b"locales"
    | b"meminfo"
    | b"misc"
    | b"partitions"
    | b"stat"
    | b"swaps"
    | b"uptime"
    | b"net/if_inet6"
    | b"version" => Virtual(directory=false)
    [.. b"registry/", .. hive]
    | [.. b"registry32/", .. hive]
    | [.. b"registry64/", .. hive] =>
      match quoted(hive).to_upper() {
        "HKEY_CURRENT_USER"
        | "HKEY_LOCAL_MACHINE"
        | "HKEY_CLASSES_ROOT"
        | "HKEY_USERS"
        | "HKEY_CURRENT_CONFIG"
        | "HKEY_PERFORMANCE_DATA" => Virtual(directory=true)
        _ => raise UnsupportedNamespace("POSIX virtual path")
      }
    b"self"
    | b"mounts"
    | b"sysvipc/sem"
    | b"sysvipc/shm"
    | b"sysvipc/msg"
    | [b'0'..<=b'9', ..] => raise UnsupportedNamespace("POSIX virtual path")
    _ => raise PathNotFound
  }
}

///|
fn Context::classify(
  self : Context,
  path : BytesView,
) -> Node raise ConversionError {
  if is_below(path, b"/proc") {
    return proc_node(child(path, 5))
  }
  if is_below(path, b"/dev") {
    let name = child(path, 4)
    match name {
      b"tty" | b"ptmx" => return Virtual(directory=false)
      b"null"
      | b"zero"
      | b"full"
      | b"random"
      | b"urandom"
      | b"windows"
      | b"mixer"
      | b"dsp"
      | b"clipboard" =>
        match self.nt_null {
          None => raise MissingContext(field="nt_null")
          Some(false) => raise NoSuchDeviceOrAddress
          Some(true) => return NullDevice
        }
      _ if reserved_mount(path) =>
        raise UnsupportedNamespace("POSIX virtual path")
      _ => ()
    }
  }
  FileSystem
}

///|
/// Expand runtime links before consuming "..". A PID or process image
/// cannot be inferred from an installation root.
/// Check virtual components when they are crossed, even if a later ".."
/// removes them from the final spelling.
fn Context::posix_key(
  self : Context,
  path : Parsed,
) -> Bytes raise ConversionError {
  if path.canonical() &&
    !is_below(path.spelling, b"/proc") &&
    !is_below(path.spelling, b"/dev") {
    return path.spelling
  }
  let parts : Array[BytesView] = []
  let mut hops = 0
  for part in components(path.tail) {
    if path.root is PosixRoot && !parts.is_empty() && parts[0] == b"proc" {
      // Crossing the process directory needs no numeric PID. A path
      // ending at self still needs the runtime to supply that spelling.
      if parts[:] is [_, b"self"] && part is (b"." | b"..") {
        if part == b".." {
          ignore(parts.pop())
        }
        continue
      }
      let link = match parts[:] {
        [_] if part == b"cygdrive" => Some(self.prefix)
        [_, b"self"] if part == b"root" => Some(b"/")
        [_, b"self"] if part == b"cwd" =>
          Some(require_value(self.posix_cwd, "posix_cwd"))
        _ => None
      }
      if link is Some(target) {
        hops += 1
        if hops > 10 {
          raise TooManyLinks
        }
        if target.has_prefix(b"//") {
          raise UnsupportedNamespace("UNC process directory")
        }
        parts.clear()
        for piece in components(target) {
          parts.push(piece)
        }
        continue
      }
    }
    if path.root is PosixRoot &&
      parts.length() >= 2 &&
      parts[0] is (b"proc" | b"dev") &&
      parts.length() <= 3 {
      if parts[:] is [b"dev", b"stdin" | b"stdout" | b"stderr"] {
        raise NotDirectory
      }
      match self.classify(assemble(PosixRoot, parts)) {
        Virtual(directory=false) | NullDevice => {
          if part is (b"." | b"..") || parts[0] == b"dev" {
            raise NotDirectory
          }
          raise PathNotFound
        }
        _ => ()
      }
    }
    match part {
      b"." => ()
      b".." => {
        if path.root is NetworkRoot &&
          parts.length() == 1 &&
          !self.server(parts[0]) {
          raise PathNotFound
        }
        ignore(parts.pop())
      }
      _ => parts.push(part)
    }
  }
  assemble(path.root, parts)
}
