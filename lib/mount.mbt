///|
/// A validated, immutable mount. Paths are stored as slash-separated narrow
/// names so that byte lengths and prefix boundaries stay unambiguous.
pub struct Mount {
  posix : Bytes
  windows : Bytes
  case : MountCase
  text_mode : Bool
  dos_names : Bool
  system : Bool?
}

///|
/// Map one absolute POSIX directory to a drive or UNC directory.
/// A root mount does not implicitly add /usr/bin or /usr/lib aliases.
pub fn Mount::new(
  posix : String,
  windows : String,
  case~ : MountCase = Sensitive,
  text_mode~ : Bool = false,
  dos_names~ : Bool = false,
  system? : Bool,
) -> Mount raise ConversionError {
  Mount::from_bytes(
    encode_text(posix),
    encode_text(windows),
    case~,
    text_mode~,
    dos_names~,
    system?,
  )
}

///|
/// Read mount fields without imposing a UTF-8 locale on fstab.
pub fn Mount::from_bytes(
  posix : BytesView,
  windows : BytesView,
  case~ : MountCase = Sensitive,
  text_mode~ : Bool = false,
  dos_names~ : Bool = false,
  system? : Bool,
) -> Mount raise ConversionError {
  let p = check_absolute(posix, Posix, "mount.posix")
  if system is None && reserved_mount(p) {
    raise InvalidContext(field="mount.posix", reason="reserved namespace")
  }
  let w = check_absolute(
    windows,
    Windows,
    "mount.windows",
    dots=system is Some(_),
  )
  check_native_path(w)
  { posix: p, windows: w, case, text_mode, dos_names, system, }
}

///|
fn upcase(unit : UInt16) -> UInt16 {
  if unit < 128 {
    return upper(unit.to_byte()).to_uint16()
  }
  for lo = 0, hi = uppercase.length() / 4; lo < hi; {
    let m = lo + (hi - lo) / 2
    let key = (uppercase[4 * m].to_uint16() << 8) |
      uppercase[4 * m + 1].to_uint16()
    if key == unit {
      return (uppercase[4 * m + 2].to_uint16() << 8) |
        uppercase[4 * m + 3].to_uint16()
    }
    if key < unit {
      continue m + 1, hi
    }
    continue lo, m
  } nobreak {
    unit
  }
}

///|
fn windows_equal(a : BytesView, b : BytesView) -> Bool {
  let x = @utf8.decode(a, ignore_bom=false) catch { _ => return false }
  let y = @utf8.decode(b, ignore_bom=false) catch { _ => return false }
  if x.length() != y.length() {
    return false
  }
  for i in 0..<x.length() {
    if upcase(x[i]) != upcase(y[i]) {
      return false
    }
  }
  true
}

///|
fn matches(name : BytesView, base : BytesView, policy : MountCase) -> Bool {
  if name.length() < base.length() || !boundary(name, base) {
    return false
  }
  if name.has_prefix(base) {
    return true
  }
  if policy == Sensitive {
    return false
  }
  for i in 0..<base.length() {
    if policy == WindowsInsensitive && (name[i] >= 128 || base[i] >= 128) {
      return windows_equal(name[:base.length()], base)
    }
    if upper(name[i]) != upper(base[i]) {
      return false
    }
  }
  true
}

///|
/// Compare mount indices rather than mutating the caller's declarations.
/// MSYS2 prefers the longest resulting POSIX name on reverse lookup.
fn ordered(
  mounts : Array[Mount],
  profile : Profile,
  reverse~ : Bool,
) -> Array[Mount] {
  let order = Array::makei(mounts.length(), i => i)
  fn rank(m : Mount) -> Int32 {
    match (profile, reverse) {
      (Cygwin, true) => -m.windows.length()
      (Msys2, true) => m.windows.length() - m.posix.length()
      (Cygwin, false) => -m.posix.length()
      (Msys2, false) => m.windows.length()
    }
  }
  fn compare(i : Int32, j : Int32) -> Int32 {
    let a = mounts[i]
    let b = mounts[j]
    let score = rank(a).compare(rank(b))
    if score != 0 {
      return score
    }
    let spelling = match (profile, reverse) {
      (Msys2, true) => a.posix.compare(b.posix)
      (Msys2, false) => a.windows.compare(b.windows)
      (Cygwin, _) if a.system is None && b.system is None => 0
      (Cygwin, true) => a.windows.compare(b.windows)
      (Cygwin, false) => a.posix.compare(b.posix)
    }
    if spelling != 0 {
      return spelling
    }
    match (a.system, b.system) {
      (Some(_), Some(true)) => -1
      (Some(_), Some(false)) => 1
      _ => i.compare(j)
    }
  }
  if mounts.any(m => m.system is Some(_)) {
    runtime_order(order, compare)
  } else {
    order.sort_by(compare)
  }
  if profile == Msys2 && !reverse {
    runtime_order(order, fn(i, j) {
      let a = mounts[i].posix
      let b = mounts[j].posix
      if a.length() > b.length() && a.has_prefix(b) {
        return -1
      }
      if b.length() > a.length() && b.has_prefix(a) {
        return 1
      }
      0
    })
  }
  order.map(i => mounts[i])
}
