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
fn dos_char(c : Char) -> Bool {
  c is ('A'..<='Z' | 'a'..<='z' | '0'..<='9') ||
  "$%'-_@~!#(){}^&".contains_char(c)
}

///|
fn simple_dos(part : StringView) -> Bool {
  short_shape(part) &&
  (
    part is ("." | "..") ||
    (!part.has_suffix(".") && part.all(c => c == '.' || dos_char(c)))
  )
}

///|
/// These are only candidates. Windows may disable alias creation, store a
/// different spelling, or assign the first number to an unrelated entry.
fn dos_part(part : StringView, limit : Int32) -> String {
  let result = StringBuilder()
  let mut count = 0
  for c in part {
    // NTFS can omit non-ASCII characters from both components, while
    // still including their UTF-16 units in the collision tag.
    if c is ('.' | ' ') || c >= '\u0080' {
      continue
    }
    if count == limit {
      break
    }
    count += 1
    result.write_char(if dos_char(c) { c } else { '_' })
  }
  result.to_string().to_upper()
}

///|
/// A later 8.3 collision can replace four stem characters with a tag
/// derived from the stored UTF-16 name. It is a lookup hint, never proof
/// of an alias. See the behavior notes for the observed NTFS convention.
fn dos_tag(name : StringView) -> String {
  let mut sum = 0
  for code in name.code_units() {
    sum = (sum * 37 + code.to_int()) & 0xffff
  }
  let value = (sum * 314159269).abs() % 1000000007
  let tag = StringBuilder()
  for shift in [0, 4, 8, 12] {
    let n = (value >> shift) & 15
    tag.write_char((if n < 10 { 48 + n } else { 55 + n }).unsafe_to_char())
  }
  tag.to_string()
}

///|
async fn short_component(prefix : String, part : StringView) -> String {
  if exists_as(prefix, follow=false) is Some(SymLink) {
    raise unsupported("cannot verify short spelling of a link")
  }
  let original = @fs.realpath(prefix) catch {
    _ => raise unsupported("cannot verify stored short name")
  }
  let stored = @path.Path(original).basename()
  let (base, ext) = match stored.rev_split_once(".") {
    Some((head, ext)) if !head.is_empty() => (head, ext)
    _ => (stored, ""[:])
  }
  let stem = dos_part(base, 6)
  let extension = dos_part(ext, 3)
  let suffix = if extension.is_empty() { "" } else { "." + extension }
  let parent = prefix[:prefix.length() - part.length()].to_owned()
  async fn verified(head : String, first : Int32, last : Int32) -> String? {
    for n in first..<=last {
      let entry = "\{head}~\{n}\{suffix}"
      let candidate = parent + entry
      if exists_as(candidate, follow=false) is Some(Directory | Regular) {
        let resolved = @fs.realpath(candidate) catch { _ => continue }
        if resolved == original {
          return Some(entry)
        }
      }
    }
    None
  }
  if stem.length() > 2 && verified(stem, 1, 4) is Some(found) {
    return found
  }
  let tagged = dos_part(base, 2) + dos_tag(stored)
  if verified(tagged, 1, 9) is Some(found) {
    return found
  }
  if verified(stem, if stem.length() > 2 { 5 } else { 1 }, 9) is Some(found) {
    return found
  }
  raise unsupported("no verified short alias for \{part}")
}

///|
async fn FileProbes::spell_name(
  self : FileProbes,
  name : String,
  short~ : Bool,
) -> String {
  if name is ("" | "." | "..") {
    return name
  }
  let cache_key = if short { ShortName(name) } else { LongName(name) }
  if self.spellings.get(cache_key) is Some(stored) {
    return stored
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
  if name == "\\\\.\\NUL" && !short {
    return name
  }
  if name == "\\\\.\\NUL" || exists_as(name) is None {
    if short {
      raise fail_cli("cannot create short name of \{name}", status=2)
    }
    return name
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
    if part.is_empty() ||
      part is ("." | "..") ||
      (short && simple_dos(part)) ||
      (!short && !short_shape(part)) ||
      (!drive && name.has_prefix("\\\\") && i < 4) {
      out.write_stringview(part)
      continue
    }
    let prefix = name[:end].to_owned()
    if short {
      out.write_string(short_component(prefix, part))
    } else if exists_as(prefix, follow=false) is Some(SymLink) {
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
  let result = out.to_string()
  if name.length() <= 512 {
    self.remember(cache_key, result)
  }
  result
}

///|
async fn FileProbes::lookup_spelling(
  self : FileProbes,
  bytes : Bytes,
  short~ : Bool,
  list~ : Bool,
) -> Bytes {
  let raw = @utf8.decode(bytes, ignore_bom=false) catch {
    _ => {
      let mode = if short { "short" } else { "long" }
      raise unsupported("\{mode}-name input is invalid in the UTF-8 locale")
    }
  }
  if !list {
    return @utf8.encode(self.spell_name(raw, short~))
  }
  let names = []
  for item in raw.split(";") {
    names.push(self.spell_name(item.to_owned(), short~))
  }
  @utf8.encode(names.join(";"))
}
