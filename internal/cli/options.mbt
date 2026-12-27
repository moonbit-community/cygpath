///|
priv enum NameStyle {
  Plain
  RootLocal
  Short
  Long
}

///|
priv struct Options {
  from : @lib.InputSyntax?
  to : @lib.OutputFormat
  absolute : Bool
  list : Bool
  prefix : @lib.UnixPrefix
  ignore_empty : Bool
  mode : Bool
  style : NameStyle
  page : Page
}

///|
priv enum Input {
  Arguments(Array[Bytes])
  File(String, options~ : Bool)
  Folder(DirectoryRequest)
}

///|
priv struct Request {
  options : Options
  input : Input
  config : Config
}

///|
priv struct Config {
  fields : Map[String, String]
  mounts : Array[(String, String)]
  policies : Map[String, @lib.MountCase]
  drives : Map[String, String]
}

///|
fn Config::empty() -> Config {
  { fields: {}, mounts: [], policies: {}, drives: {}, }
}

///|
fn Config::profile(self : Config) -> @lib.Profile {
  if self.fields.get("profile") == Some("msys2") {
    Msys2
  } else {
    Cygwin
  }
}

///|
fn Config::offline(self : Config) -> Bool {
  !self.mounts.is_empty() ||
  !self.policies.is_empty() ||
  !self.drives.is_empty() ||
  self.fields.keys().any(k => k != "profile")
}

///|
fn mount_key(s : String) -> String {
  let key = s.trim_end(chars="/")
  if key.is_empty() {
    "/"
  } else {
    key.to_owned()
  }
}

///|
fn Config::add(
  self : Config,
  key : String,
  value : String,
  second : String,
) -> Unit raise CommandError {
  match key {
    "mount" => self.mounts.push((value, second))
    "mount-case" => {
      let name = mount_key(value)
      let policy : @lib.MountCase = match second {
        "sensitive" => Sensitive
        "ascii-insensitive" => AsciiInsensitive
        "windows-insensitive" => WindowsInsensitive
        _ => raise invalid("unknown mount case policy")
      }
      if self.policies.get(name) is Some(old) && old != policy {
        raise invalid("conflicting mount case policies")
      }
      self.policies[name] = policy
    }
    "drive-cwd" => {
      let letter = value.to_upper()
      if self.drives.contains(letter) {
        raise invalid("duplicate --drive-cwd")
      }
      self.drives[letter] = second
    }
    "profile" if !(value is ("cygwin" | "msys2")) =>
      raise invalid("--profile requires cygwin or msys2")
    _ => {
      if self.fields.get(key) is Some(old) && old != value {
        raise invalid("conflicting values for --\{key}")
      }
      self.fields[key] = value
    }
  }
}

///|
fn Config::snapshot(
  self : Config,
  windows_cwd? : String,
  nt_null? : Bool,
) -> @lib.Context raise {
  let specs = self.mounts.copy()
  if self.fields.get("root") is Some(root) {
    specs.push(("/", root))
  }
  let pending = self.policies.copy()
  let mounts = []
  for (key, native) in specs {
    let name = mount_key(key)
    let policy = self.policies.get(name).unwrap_or(Sensitive)
    pending.remove(name)
    mounts.push(@lib.Mount::new(key, native, case=policy))
  }
  if !pending.is_empty() {
    raise invalid("--mount-case requires a matching mount")
  }
  let cwd = if self.offline() {
    self.fields.get("windows-cwd")
  } else {
    windows_cwd
  }
  @lib.Context::new(
    profile=self.profile(),
    mounts~,
    drive_prefix?=self.fields.get("drive-prefix"),
    posix_cwd?=self.fields.get("posix-cwd"),
    windows_cwd?=cwd,
    drive_cwds=self.drives,
    nt_null?,
  )
}
