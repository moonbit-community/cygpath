///|
/// For whole batches in one directory, a listing can answer many more
/// questions than a separate lookup for each possible spelling.
priv struct DirectoryNames {
  names : @hashset.HashSet[String]
  // Only a complete, unambiguous listing can rule out a suffix.
  suffixes : @hashset.HashSet[String]?
}

///|
const ScanBudget = 65536

///|
const ShortStemBudget = 2048

///|
/// A short stem can have an unlisted .exe or .lnk alias. Indexing these
/// suffixes would not save a point lookup.
fn possible_alias_stem(leaf : StringView) -> Bool {
  leaf.length() <= 8 && !leaf.contains(".")
}

///|
async fn DirectoryNames::read(
  parent : String,
  budget~ : Int32 = ScanBudget,
) -> DirectoryNames {
  let dir = @fs.opendir(parent)
  defer dir.close()
  let names = @hashset.HashSet([])
  let suffixes = @hashset.HashSet([])
  let mut unambiguous = true
  let mut left = budget
  while dir.next(include_hidden=true) is Some(entry) {
    let name = entry.name
    // Bound both the number of entries and their UTF-16 text. A partial
    // listing still proves that every exact spelling already seen exists.
    left -= 16 + name.length()
    if left < 0 {
      return { names, suffixes: None, }
    }
    names.insert(name)
    if unambiguous &&
      name.rev_split_once(".") is Some((stem, ext)) &&
      ext.length() == 3 &&
      ext.to_upper() is ("EXE" | "LNK") {
      if !stem.all(c => c < '\u0080') {
        unambiguous = false
        continue
      }
      if !possible_alias_stem(stem) {
        suffixes.insert(stem.to_upper().to_owned())
      }
    }
  }
  { names, suffixes: if unambiguous { Some(suffixes) } else { None }, }
}

///|
/// Exact entries of every kind take priority. For a miss, avoid negative
/// inference about potential 8.3 aliases or Unicode case equivalence.
/// A possible executable or shortcut must first lose to any exact match.
fn DirectoryNames::unchanged(self : DirectoryNames, leaf : StringView) -> Bool {
  if self.names.contains(leaf.to_owned()) {
    return true
  }
  guard self.suffixes is Some(suffixes) else { return false }
  self.names.is_empty() ||
  (
    !possible_alias_stem(leaf) &&
    !leaf.has_suffix(" ") &&
    !leaf.has_suffix(".") &&
    leaf.all(c => c < '\u0080') &&
    !suffixes.contains(leaf.to_upper().to_owned())
  )
}

///|
const ScanAfter = 12

///|
/// Enumerate at most once per input buffer. Never require list permission
/// merely to convert a name. Unresolved entries keep using point lookups.
async fn FileProbes::unchanged(
  self : FileProbes,
  path : String,
  plain~ : Bool,
) -> Bool {
  if path.length() >= 256 || path.get(1) != Some(':') {
    return false
  }
  guard path.rev_find("\\") is Some(pos) && pos >= 2 else { return false }
  if self.probes < ScanAfter && self.kinds.contains(path) {
    return false
  }
  let parent = path[:pos + 1]
  if self.parent[:] != parent {
    if self.probes >= ScanAfter {
      return false
    }
    self.parent = parent.to_owned()
    self.probes = 0
  }
  if self.probes < ScanAfter {
    self.probes += 1
    if self.probes == ScanAfter {
      let leaf = path[pos + 1:]
      let budget = if possible_alias_stem(leaf) {
        ShortStemBudget
      } else {
        ScanBudget
      }
      self.siblings = Some(DirectoryNames::read(self.parent, budget~)) catch {
        @os_error.OsError(_, ..) => None
        e => raise e
      }
    }
  }
  guard self.siblings is Some(siblings) else { return false }
  let leaf = path[pos + 1:]
  if siblings.unchanged(leaf) {
    return true
  }
  // After a run of misses, check both suffixes first. If neither exists,
  // the requested spelling wins whether the exact leaf exists or not.
  // A hit or inconclusive probe goes through the exact-first path.
  if self.misses_only &&
    plain &&
    leaf.length() <= 251 &&
    may_append_exe(path) &&
    !leaf.has_suffix(".") &&
    leaf.all(c => dos_char(c) || c == '.') &&
    !self.kinds.contains(path) {
    try {
      if self.cached_kind(path + ".exe") is MissingLeaf &&
        self.cached_kind(path + ".lnk") is MissingLeaf {
        return true
      }
    } catch {
      CommandError::_ | @lib.NotDirectory => ()
      e => raise e
    }
    self.misses_only = false
  }
  false
}
