///|
/// Standard Shell Link header with HasName and HasRelativePath. A Cygwin
/// shortcut may also carry an item ID list before its description.
fn shortcut(data : BytesView) -> Bool {
  if data.length() < 78 ||
    !data.has_prefix(
      b"L\x00\x00\x00\x01\x14\x02\x00\x00\x00\x00\x00\xc0\x00\x00\x00\x00\x00\x00F",
    ) ||
    !(data[20:24] is (b"\x0c\x00\x00\x00" | b"\x0d\x00\x00\x00")) ||
    data[60:64] != b"\x01\x00\x00\x00" {
    return false
  }
  let desc = if data[20] == 13 {
    78 + data[76].to_int() + 256 * data[77].to_int()
  } else {
    76
  }
  desc + 2 <= data.length() && data[desc:desc + 2] != b"\x00\x00"
}

///|
fn link_cookie(data : BytesView) -> Bool {
  guard data.strip_prefix(b"!<symlink>") is Some(target) else { return false }
  if target.has_prefix(b"\xff\xfe") {
    return target.length() >= 4 && target[2:4] != b"\x00\x00"
  }
  let n = target.find(b"\x00").unwrap_or(target.length())
  n > 0 && n <= 4096
}

///|
/// MoonBit cannot query Windows FILE_ATTRIBUTE_SYSTEM. Check plausible
/// link contents before handing a file to the record reader. Peeking keeps
/// ordinary input intact, even for a file opened through an executable suffix.
async fn inspect_input(file : @fs.File, name : String) -> Unit {
  let size = file.size()
  if size < 11 {
    return
  }
  let is_lnk = name.to_lower().has_suffix(".lnk") && size <= 262144L
  let limit = if is_lnk { 65535 + 80 } else { 4096 + 11 }
  let data = file.peek_exactly(size.min(limit.to_int64()).to_int()) catch {
    _ => raise fail_cli("input-read-error: cannot inspect \{name.escape()}")
  }
  if link_cookie(data) {
    raise unsupported(
      "system-file link detection needs Windows file attributes",
    )
  }
  if is_lnk && shortcut(data) && !@fs.can_write(name) {
    raise unsupported("Cygwin shortcut detection needs Windows file attributes")
  }
}

///|
async fn check_shortcut(name : String) -> Unit {
  if @fs.can_write(name) {
    return
  }
  guard open_read(name) is Open(file) else { return }
  defer file.close()
  inspect_input(file, name)
}

///|
/// Compare the complete marker with the trusted, independently constructed
/// target. Never use a filename supplied by the contents of a regular file.
fn system_etc_marker(target : String) -> Bytes {
  let expected = @buffer.from_bytes(b"!<symlink>\xff\xfe")
  expected.write_string_utf16le("/proc/cygdrive/")
  expected.write_string_utf16le(target[:1].to_lower())
  expected.write_string_utf16le(
    target[2:].to_owned().replace_all(old="\\", new="/"),
  )
  expected.write_uint16_le(0)
  expected.to_bytes()
}

///|
/// Default Cygwin installations expose a few Windows network databases
/// through /etc. Only display these verified conventional paths. Input
/// files always retain the stricter attribute checks in inspect_input.
async fn system_etc_link(
  root : String,
  full : String,
  leaf : String,
) -> String? {
  let expected = @path.Path(root).join(@path.Path("etc")).join(@path.Path(leaf))
  if !expected.equal(@path.Path(full)) ||
    exists_as(full, follow=false) != Some(Regular) {
    return None
  }
  let dir = system_root()
  guard dir.get(1) == Some(':') else { return None }
  let target = dir + "\\System32\\drivers\\etc\\" + leaf
  let marker = system_etc_marker(target)
  let input = @fs.open(full, mode=ReadOnly)
  defer input.close()
  if input.kind() == Regular &&
    input.size() == marker.length().to_int64() &&
    input.read_exactly(marker.length()) == marker &&
    exists_as(target) is Some(Regular) {
    return Some(target)
  }
  None
}
