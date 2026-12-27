///|
const Version = "0.4.0"

///|
let usage =
  #|Usage: cygpath [OPTION]... NAME...
  #|       cygpath [OPTION]... -f FILE [-o]
  #|       cygpath [OPTION]... (-D|-H|-O|-P|-W|-S|-F ID)
  #|Run cygpath --help for options.

///|
let help =
  #|Usage: cygpath [OPTION]... NAME...
  #|       cygpath [OPTION]... -f FILE [-o]
  #|       cygpath [OPTION]... (-D|-H|-O|-P|-W|-S|-F ID)
  #|
  #|Convert between Windows and Cygwin or MSYS2 names.
  #|
  #|  -u, --unix              POSIX output (default)
  #|  -w, --windows           Windows output
  #|  -m, --mixed             Windows output with forward slashes
  #|  -t, --type TYPE         unix, windows, mixed or dos
  #|  -a, --absolute          resolve relative names against the selected cwd
  #|  -p, --path              convert each operand as a PATH list
  #|  -U, --proc-cygdrive     use /proc/cygdrive for unmapped drives
  #|  -r, --root-local        prepend the extended prefix to a Windows name
  #|  -C, --codepage CP       UTF8, ANSI, OEM or a numeric Windows code page
  #|  -f, --file FILE         read records from FILE, or - for stdin
  #|  -o, --option            allow option records in -f input
  #|  -i, --ignore            ignore missing or empty names
  #|
  #|      --profile PROFILE   cygwin (/cygdrive) or msys2 (/)
  #|      --from SYNTAX       windows or posix input
  #|      --root DIR          map / to an absolute Windows directory
  #|      --mount PATH DIR    map an additional POSIX directory
  #|      --mount-case PATH POLICY
  #|                          sensitive, ascii-insensitive, windows-insensitive
  #|      --drive-prefix DIR  set the POSIX directory for drives
  #|      --posix-cwd DIR     absolute POSIX working directory
  #|      --windows-cwd DIR   absolute Windows working directory
  #|      --drive-cwd X DIR   validate per-drive metadata
  #|
  #|  -M, --mode              report mount mode
  #|  -d, --dos               request Windows short names
  #|  -s, --short-name        request verified 8.3 names with -w or -m
  #|  -l, --long-name         look up stored names with -w or -m
  #|  -W, --windir            Windows directory
  #|  -S, --sysdir            Windows system directory
  #|  -D, --desktop           desktop directory
  #|  -H, --homeroot          parent of user profiles
  #|  -O, --mydocs            documents directory
  #|  -P, --smprograms        Start Menu programs
  #|  -A, --allusers          select the shared folder for -D, -O or -P
  #|  -F, --folder ID         query a Windows folder by numeric CSIDL
  #|  -h, --help              display this help
  #|  -V, --version           display version
  #|
  #|On Windows, set CYGPATH_ROOT to select an installed runtime or use explicit
  #|mappings. Set CYGPATH_FOLDER_<decimal ID> for redirected folders. Supply
  #|CYGPATH_ANSI_CP or CYGPATH_OEM_CP for non-ASCII names with ANSI or OEM.
  #|Closing handles and reading arbitrary Shell or registry state are unsupported.

///|
priv suberror CommandError {
  Stop(String)
  Failure(Int32, Bytes)
}

///|
fn fail_cli(message : String, status~ : Int32 = 1) -> CommandError {
  Failure(status, @utf8.encode("cygpath: " + message))
}

///|
fn unsupported(what : String) -> CommandError {
  fail_cli("unsupported-capability: \{what.escape()}")
}

///|
fn option_error(reason : String) -> CommandError {
  fail_cli(reason + "\nTry \u0060cygpath --help' for more information.")
}

///|
fn invalid(reason : String) -> CommandError {
  fail_cli("invalid-options: \{reason.escape()}")
}

///|
fn errno(e : @lib.ConversionError) -> String? {
  match e {
    PathTooLong => Some("File name too long")
    InvalidDrivePrefix | PathNotFound => Some("No such file or directory")
    InvalidWindowsPrefix => Some("Invalid argument")
    NotDirectory => Some("Not a directory")
    NoSuchDeviceOrAddress => Some("No such device or address")
    TooManyLinks => Some("Too many levels of symbolic links")
    _ => None
  }
}

///|
fn conversion_error(
  e : @lib.ConversionError,
  input~ : BytesView = b"",
  list~ : Bool = false,
) -> CommandError {
  if errno(e) is Some(message) {
    let reason = if list { "Unknown error -1" } else { message }
    return Failure(
      1,
      b"cygpath: error converting \"" +
      input.to_owned() +
      @utf8.encode("\" - \{reason}"),
    )
  }
  match e {
    EmptyPath => fail_cli("can't convert empty path")
    InvalidContext(field~, reason~) =>
      fail_cli("invalid-context: \{field}: \{reason}")
    MissingContext(field~) => fail_cli("missing-context: \{field.escape()}")
    InvalidPath(reason~, offset~) =>
      fail_cli("invalid-path: \{reason} at offset \{offset}", status=2)
    NetworkServerLookup(server) =>
      fail_cli("network server presence required for \{server.escape()}")
    UnsupportedNamespace(kind) =>
      fail_cli("unsupported-namespace: \{kind.escape()}", status=2)
    UnrepresentablePath(reason) =>
      fail_cli("unrepresentable-path: \{reason}", status=2)
    ListEntryError(cause, ..) => conversion_error(cause, input~, list=true)
    _ => fail_cli("invalid path")
  }
}
