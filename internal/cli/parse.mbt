///|
/// Only upstream flags participate in unique-prefix expansion.
let official : Map[String, Char] = {
  "unix": 'u',
  "windows": 'w',
  "mixed": 'm',
  "type": 't',
  "dos": 'd',
  "mode": 'M',
  "path": 'p',
  "absolute": 'a',
  "proc-cygdrive": 'U',
  "long-name": 'l',
  "short-name": 's',
  "root-local": 'r',
  "codepage": 'C',
  "allusers": 'A',
  "desktop": 'D',
  "homeroot": 'H',
  "mydocs": 'O',
  "smprograms": 'P',
  "sysdir": 'S',
  "windir": 'W',
  "folder": 'F',
  "close": 'c',
  "file": 'f',
  "option": 'o',
  "ignore": 'i',
  "help": 'h',
  "version": 'V',
}

///|
fn expand(key : String) -> Char raise CommandError {
  if official.get(key) is Some(flag) {
    return flag
  }
  let mut found = None
  for k, flag in official {
    if k.has_prefix(key) {
      if found is Some(_) {
        raise option_error("ambiguous option -- \{key}")
      }
      found = Some(flag)
    }
  }
  guard found is Some(flag) else {
    raise option_error("unknown option -- \{key}")
  }
  flag
}

///|
fn requires_value(c : Char) -> Bool {
  c is ('C' | 'F' | 'c' | 't' | 'f')
}

///|
fn usage_error(ignore_missing : Bool) -> CommandError {
  if ignore_missing {
    Stop("")
  } else {
    Failure(1, @utf8.encode(usage))
  }
}

///|
/// A record has one option token. Only a value-taking switch may consume
/// the raw tail as text. Otherwise it remains one byte-valued operand.
priv struct Cursor {
  args : ArrayView[String]
  mut index : Int32
  mut tail : BytesView?
}

///|
fn Cursor::take(self : Cursor, key : String) -> String raise CommandError {
  if self.index < self.args.length() {
    self.index += 1
    return self.args[self.index - 1]
  }
  guard self.tail is Some(value) else {
    raise option_error("option requires an argument -- \{key}")
  }
  self.tail = None
  @utf8.decode(value, ignore_bom=false) catch {
    _ => raise invalid("invalid option value")
  }
}

///|
priv enum DirectoryRequest {
  Profiles
  Fixed(UInt32)
  Numeric(String)
}

///|
fn DirectoryRequest::select(
  self : DirectoryRequest,
  all_users~ : Bool,
) -> DirectoryRequest {
  if !all_users {
    return self
  }
  match self {
    Fixed(16) => Fixed(25)
    Fixed(5) => Fixed(46)
    Fixed(2) => Fixed(23)
    _ => self
  }
}

///|
priv struct Switches {
  flags : @hashset.HashSet[Char]
  mut from : @lib.InputSyntax?
  mut page : Page
  mut file : String?
  mut folder : DirectoryRequest?
}

///|
/// Actions that end parsing take effect immediately. Conflicts between
/// switches are checked after scanning, including -i and -o precedence.
fn Switches::add(
  self : Switches,
  flag : Char,
  value : String,
  record : Bool,
) -> Unit raise CommandError {
  let flags = self.flags
  let key = if flag == 't' {
    match value.strip_prefix("=").unwrap_or(value[:]).to_lower() {
      "dos" => 'd'
      "unix" => 'u'
      "mixed" => 'm'
      "windows" => 'w'
      _ => raise usage_error(flags.contains('i'))
    }
  } else {
    flag
  }
  match key {
    'h' => raise Stop(help)
    'V' => raise Stop("cygpath (MoonBit) \{Version}\nProfiles: cygwin, msys2")
    'o' | 'f' if record => raise usage_error(flags.contains('i'))
    'i'
    | 'u'
    | 'w'
    | 'm'
    | 'M'
    | 'a'
    | 'U'
    | 'p'
    | 's'
    | 'd'
    | 'l'
    | 'r'
    | 'o'
    | 'A' => flags.insert(key)
    'f' => self.file = Some(value)
    'C' => {
      guard parse_page(value) is Some(p) else {
        raise usage_error(flags.contains('i'))
      }
      self.page = p
    }
    'c' =>
      match number(value, radix=16, prefix=true) {
        Some(0 | 0xffffffffffffffff | 0xfffffffffffffffe) => ()
        _ => raise unsupported("closing host process handles is not supported")
      }
    'W' => self.folder = Some(Fixed(0x24))
    'S' => self.folder = Some(Fixed(0x25))
    'D' => self.folder = Some(Fixed(16))
    'H' => self.folder = Some(Profiles)
    'O' => self.folder = Some(Fixed(5))
    'P' => self.folder = Some(Fixed(2))
    'F' => self.folder = Some(Numeric(value))
    _ => raise option_error("unknown option -- \{key}")
  }
}

///|
fn Switches::finish(
  self : Switches,
  names : Array[Bytes],
  config : Config,
) -> Request raise CommandError {
  let flags = self.flags
  let per_record = flags.contains('o')
  let ignore_empty = flags.contains('i')
  let unix = flags.contains('u')
  let mixed = flags.contains('m')
  let win = flags.contains('w') || mixed || flags.contains('d')
  let short = flags.contains('s') || flags.contains('d')
  let long = flags.contains('l')
  let root_local = flags.contains('r')
  if (per_record && self.file is None) ||
    (unix && win && !per_record) ||
    (flags.contains('M') && (unix || win) && !per_record) ||
    (short && long) ||
    (root_local && (mixed || short || long)) ||
    ((short || long || root_local) && !win) {
    raise usage_error(ignore_empty)
  }
  let to : @lib.OutputFormat = if unix || (!win && !per_record) {
    Posix
  } else if mixed {
    Mixed
  } else {
    Windows
  }
  let style : NameStyle = if long {
    Long
  } else if short {
    Short
  } else if root_local {
    RootLocal
  } else {
    Plain
  }
  let options = {
    from: self.from,
    to,
    absolute: flags.contains('a'),
    list: flags.contains('p'),
    prefix: if flags.contains('U') {
      @lib.ProcCygdrive
    } else {
      Configured
    },
    ignore_empty,
    mode: flags.contains('M'),
    style,
    page: if to == Posix {
      Utf8
    } else {
      self.page.configured()
    },
  }
  let input : Input = match (self.file, self.folder) {
    (Some(_), _) | (_, Some(_)) if !names.is_empty() =>
      raise usage_error(ignore_empty)
    (Some(path), _) => File(path, options=per_record)
    (_, Some(req)) => Folder(req.select(all_users=flags.contains('A')))
    _ if names.is_empty() => raise usage_error(ignore_empty)
    _ => Arguments(names)
  }
  { input, config, options, }
}

///|
fn parse(
  args : ArrayView[String],
  record~ : Bool = false,
  tail? : BytesView,
) -> Request raise CommandError {
  let switches : Switches = {
    flags: @hashset.HashSet([]),
    from: None,
    page: Utf8,
    file: None,
    folder: None,
  }
  let cursor : Cursor = { args, index: 0, tail, }
  let config = Config::empty()
  let names = []
  let mut ended = false
  while cursor.index < args.length() {
    let arg = args[cursor.index]
    cursor.index += 1
    if ended || arg == "-" || !arg.has_prefix("-") {
      names.push(@utf8.encode(arg))
      continue
    }
    if arg == "--" {
      ended = true
      continue
    }
    if !arg.has_prefix("--") {
      for i, c in arg[1:] {
        if requires_value(c) {
          let value = if i + 2 < arg.length() {
            arg[i + 2:].to_owned()
          } else {
            cursor.take(c.to_string())
          }
          switches.add(c, value, record)
          break
        }
        switches.add(c, "", record)
      }
      continue
    }
    let (key, attached) = match arg[2:].split_once("=") {
      Some((k, v)) => (k.to_owned(), Some(v.to_owned()))
      None => (arg[2:].to_owned(), None)
    }
    fn value() -> String raise CommandError {
      if attached is Some(v) {
        v
      } else {
        cursor.take(key)
      }
    }
    match key {
      "from" =>
        switches.from = match value() {
          "windows" => Some(Windows)
          "posix" => Some(Posix)
          _ => raise invalid("--from requires windows or posix")
        }
      "profile"
      | "root"
      | "mount"
      | "mount-case"
      | "drive-prefix"
      | "drive-cwd"
      | "posix-cwd"
      | "windows-cwd" => {
        if record {
          raise invalid("context options cannot change in a file record")
        }
        let first = value()
        let extra = if key is ("mount" | "mount-case" | "drive-cwd") {
          cursor.take(key)
        } else {
          ""
        }
        config.add(key, first, extra)
      }
      _ => {
        let flag = expand(key)
        if attached is Some(_) && !requires_value(flag) {
          raise option_error("option doesn't take an argument -- \{key}")
        }
        switches.add(
          flag,
          if requires_value(flag) {
            value()
          } else {
            ""
          },
          record,
        )
      }
    }
  }
  if cursor.tail is Some(name) {
    names.push(name.to_owned())
  }
  switches.finish(names, config)
}
