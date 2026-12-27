///|
/// Installation conventions. Neither profile discovers the host installation.
#derive(Eq, @debug.Debug)
pub(all) enum Profile {
  Cygwin
  Msys2
}

///|
/// Input syntax determines list delimiters before individual names are parsed.
#derive(Eq, Debug)
pub(all) enum InputSyntax {
  Windows
  Posix
}

///|
/// How a Windows name reaches the POSIX converter. The CLI prepares a
/// single argument using wide-character rules. Lists keep narrow prefixes.
#derive(Eq, Debug)
pub(all) enum WindowsInput {
  Path
  Argument
  ListMember
}

///|
#derive(Eq, Debug)
pub(all) enum OutputFormat {
  Posix
  Windows
  Mixed
}

///|
/// Only affects drive names without a matching mount.
#derive(Eq, Debug)
pub(all) enum UnixPrefix {
  Configured
  ProcCygdrive
}

///|
#derive(Eq, Debug)
pub(all) enum MountCase {
  Sensitive
  AsciiInsensitive
  WindowsInsensitive
}

///|
/// Conversion failures contain no host errors. Member indices start at zero.
#derive(Eq, Debug)
pub(all) suberror ConversionError {
  EmptyPath
  PathTooLong
  InvalidDrivePrefix
  InvalidWindowsPrefix
  NotDirectory
  PathNotFound
  NoSuchDeviceOrAddress
  TooManyLinks
  InvalidPath(reason~ : String, offset~ : Int32)
  InvalidContext(field~ : String, reason~ : String)
  MissingContext(field~ : String)
  NetworkServerLookup(String)
  UnsupportedNamespace(String)
  UnrepresentablePath(String)
  ListEntryError(index~ : Int32, ConversionError)
}

///|
/// Host lookups distinguish ordinary names from entries in the runtime's
/// virtual directories. A virtual name is never an instruction to open it.
#derive(Eq, Debug)
pub(all) enum Node {
  FileSystem
  Virtual(directory~ : Bool)
  Network
  NullDevice
}

///|
priv enum Root {
  Relative
  PosixRoot
  Drive(Byte)
  DriveRelative(Byte)
  CurrentDrive
  NetworkRoot
}

///|
fn letter(b : Byte) -> Bool {
  b is (b'A'..<=b'Z' | b'a'..<=b'z')
}

///|
fn upper(b : Byte) -> Byte {
  if b is (b'a'..<=b'z') {
    b - 32
  } else {
    b
  }
}

///|
fn slash(b : Byte) -> Bool {
  b == b'/' || b == b'\\'
}

///|
fn has_drive(s : BytesView) -> Bool {
  s.length() >= 2 && s[1] == b':' && letter(s[0])
}

///|
fn quoted(s : BytesView) -> String {
  @utf8.decode_lossy(s, ignore_bom=false)
}

///|
fn text(s : BytesView) -> String raise ConversionError {
  @utf8.decode(s, ignore_bom=false) catch {
    _ => raise UnrepresentablePath("result contains non-UTF-8 filename bytes")
  }
}

///|
fn require_value(value : Bytes?, field : String) -> Bytes raise ConversionError {
  guard value is Some(s) else { raise MissingContext(field~) }
  s
}
