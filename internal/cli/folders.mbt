///|
/// Default Windows known-folder locations. A Shell namespace object (such
/// as Control Panel) need not have a filesystem representation.
fn folder_parts(id : UInt32) -> (String, String)? {
  let relative = match id {
    0 | 16 => ("USERPROFILE", "Desktop")
    2 => ("APPDATA", "Microsoft\\Windows\\Start Menu\\Programs")
    5 => ("USERPROFILE", "Documents")
    6 | 31 => ("USERPROFILE", "Favorites")
    7 | 29 => ("APPDATA", "Microsoft\\Windows\\Start Menu\\Programs\\Startup")
    8 => ("APPDATA", "Microsoft\\Windows\\Recent")
    9 => ("APPDATA", "Microsoft\\Windows\\SendTo")
    11 => ("APPDATA", "Microsoft\\Windows\\Start Menu")
    13 => ("USERPROFILE", "Music")
    14 => ("USERPROFILE", "Videos")
    19 => ("APPDATA", "Microsoft\\Windows\\Network Shortcuts")
    20 => ("SystemRoot", "Fonts")
    21 => ("APPDATA", "Microsoft\\Windows\\Templates")
    22 => ("ProgramData", "Microsoft\\Windows\\Start Menu")
    23 => ("ProgramData", "Microsoft\\Windows\\Start Menu\\Programs")
    24 | 30 =>
      ("ProgramData", "Microsoft\\Windows\\Start Menu\\Programs\\Startup")
    25 => ("PUBLIC", "Desktop")
    26 => ("APPDATA", "")
    27 => ("APPDATA", "Microsoft\\Windows\\Printer Shortcuts")
    28 => ("LOCALAPPDATA", "")
    32 => ("LOCALAPPDATA", "Microsoft\\Windows\\INetCache")
    33 => ("LOCALAPPDATA", "Microsoft\\Windows\\INetCookies")
    34 => ("LOCALAPPDATA", "Microsoft\\Windows\\History")
    35 => ("ProgramData", "")
    36 => ("SystemRoot", "")
    37 => ("SystemRoot", "System32")
    38 => ("ProgramFiles", "")
    39 => ("USERPROFILE", "Pictures")
    40 => ("USERPROFILE", "")
    41 => ("SystemRoot", "SysWOW64")
    42 => ("ProgramFiles(x86)", "")
    43 => ("CommonProgramFiles", "")
    44 => ("CommonProgramFiles(x86)", "")
    45 => ("ProgramData", "Microsoft\\Windows\\Templates")
    46 => ("PUBLIC", "Documents")
    47 =>
      (
        "ProgramData", "Microsoft\\Windows\\Start Menu\\Programs\\Administrative Tools",
      )
    48 =>
      (
        "APPDATA", "Microsoft\\Windows\\Start Menu\\Programs\\Administrative Tools",
      )
    53 => ("PUBLIC", "Music")
    54 => ("PUBLIC", "Pictures")
    55 => ("PUBLIC", "Videos")
    56 => ("SystemRoot", "resources")
    59 => ("LOCALAPPDATA", "Microsoft\\Windows\\Burn\\Burn")
    _ => return None
  }
  Some(relative)
}

///|
fn folder_env(key : String) -> @path.Path? raise CommandError {
  guard @env.get_env_var(key) is Some(dir) && !dir.is_empty() else {
    return None
  }
  let path = @path.Path(dir)
  guard path.is_absolute() &&
    (dir.get(1) == Some(':') || dir.has_prefix("\\\\")) else {
    raise invalid("\{key} must be an absolute Windows directory")
  }
  Some(path.normalize())
}

///|
/// The caller may supply a redirected folder explicitly. Avoid returning
/// conventional names for unverified locations, or creating missing folders.
async fn DirectoryRequest::lookup(
  self : DirectoryRequest,
  to : @lib.OutputFormat,
) -> String? {
  let number = match self {
    Numeric(value) => {
      guard number(value, radix=0) is Some(n) && n.to_int() >= 0 else {
        raise fail_cli("syntax error in special folder ID \{value}")
      }
      n.to_uint()
    }
    Fixed(id) => id
    Profiles => 40U
  }
  guard number <= 65535 && folder_parts(number & 255) is Some((key, tail)) else {
    return None
  }
  if !windows {
    raise unsupported("system-directory lookup requires a Windows host")
  }
  let id = number & 255
  let dir = if self is Profiles {
    guard folder_env("PUBLIC") is Some(shared) else {
      raise unsupported("profiles directory requires PUBLIC")
    }
    shared.dirname().to_string()
  } else if folder_env("CYGPATH_FOLDER_\{id}") is Some(redirected) {
    redirected.to_string()
  } else {
    let base = if key == "SystemRoot" {
      @path.Path(system_root())
    } else {
      guard folder_env(key) is Some(path) else {
        raise unsupported(
          "special folder requires \{key} or CYGPATH_FOLDER_\{id}",
        )
      }
      path
    }
    // GetSystemDirectory and the numeric Shell query differ in spelling.
    if self is Fixed(37) && to != Posix {
      base.join(@path.Path("system32")).to_string()
    } else if tail.is_empty() {
      base.to_string()
    } else {
      base.join(@path.Path(tail)).to_string()
    }
  }
  if exists_as(dir) is Some(Directory) {
    if to == Posix {
      let actual = @fs.realpath(dir) catch { _ => return Some(dir) }
      if @path.Path(actual).equal(@path.Path(dir)) {
        return Some(actual)
      }
    }
    return Some(dir)
  }
  if (number & 0xc000) != 0 {
    raise unsupported("cannot create or retrieve a missing Shell folder")
  }
  None
}
