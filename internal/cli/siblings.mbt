///|
/// For whole batches in one directory, a listing can answer many more
/// questions than a separate lookup for each possible spelling.
priv struct DirectoryNames {
  names : Map[String, Bool]
  suffixes : @hashset.HashSet[String]
  ascii : Bool
}

///|
async fn DirectoryNames::read(
  parent : String,
  limit~ : Int32 = 4096,
) -> DirectoryNames? {
  let dir = @fs.opendir(parent)
  defer dir.close()
  let names : Map[String, Bool] = Map([])
  let suffixes = @hashset.HashSet([])
  let mut ascii = true
  while dir.next(include_hidden=true) is Some(entry) {
    if names.length() >= limit {
      return None
    }
    let name = entry.name
    names[name] = entry.is_dir
    if name.rev_split_once(".") is Some((stem, ext)) &&
      ext.length() == 3 &&
      ext.to_upper() is ("EXE" | "LNK") {
      if !stem.all(c => c < '\u0080') {
        ascii = false
      }
      suffixes.insert(stem.to_upper().to_owned())
    }
  }
  Some({ names, suffixes, ascii, })
}

///|
/// Exact entries of every kind take priority. For a miss, avoid negative
/// inference about potential 8.3 aliases or Unicode case equivalence.
/// A possible executable or shortcut must first lose to any exact match.
fn DirectoryNames::unchanged(self : DirectoryNames, leaf : StringView) -> Bool {
  if self.names.contains(leaf.to_owned()) || self.names.is_empty() {
    return true
  }
  self.ascii &&
  (leaf.length() > 8 || leaf.contains(".")) &&
  !leaf.has_suffix(" ") &&
  !leaf.has_suffix(".") &&
  leaf.all(c => c < '\u0080') &&
  !self.suffixes.contains(leaf.to_upper().to_owned())
}

///|
const ScanAfter = 12

///|
/// Enumerate at most once per input buffer. Never require list permission
/// merely to convert a name. Large or inaccessible folders use point lookups.
async fn FileProbes::unchanged(self : FileProbes, path : String) -> Bool {
  if path.length() >= 256 || path.get(1) != Some(':') {
    return false
  }
  guard path.rev_find("\\") is Some(pos) && pos >= 2 else { return false }
  let parent = path[:pos + 1]
  if self.parent[:] != parent {
    if self.probes >= ScanAfter {
      return false
    }
    self.parent = parent.to_owned()
    self.probes = 0
    self.has_executables = false
  }
  if self.probes < ScanAfter {
    if self.kinds.contains(path) {
      return false
    }
    self.probes += 1
    if self.probes == ScanAfter {
      let leaf = path[pos + 1:]
      let limit = if !self.has_executables &&
        leaf.length() <= 8 &&
        !leaf.contains(".") {
        64
      } else {
        4096
      }
      self.siblings = DirectoryNames::read(self.parent, limit~) catch {
        @os_error.OsError(_, ..) => None
        e => raise e
      }
    }
  }
  self.siblings is Some(siblings) && siblings.unchanged(path[pos + 1:])
}
