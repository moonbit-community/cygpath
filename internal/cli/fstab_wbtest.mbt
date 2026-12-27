///|
async test "mount snapshot keeps source flags at bind time and handles octal fields" {
  let t = Table::new("C:/rt", Cygwin)
  for
    line in [
      b"# comment \xff", b"E:/Source\\040Tree /src ntfs text,posix=0,user", b"/SRC/generated /saved none bind",
      b"E:/tools /tools ntfs binary,dos", b"unqualified /invalid ntfs binary", b"none /drives cygdrive binary",
    ] {
    ignore(t.insert(line, system=true)) catch {
      @lib.InvalidContext(_) if line.has_prefix(b"unqualified") => ()
      e => raise e
    }
  }
  t.automatic()
  ignore(t.insert(b"D:/new /src ntfs binary", system=false))
  let ctx = t.context()
  assert_eq(ctx.convert("/src", from=Posix, to=Mixed), "D:/new")
  assert_eq(
    ctx.convert("/SAVED/q", from=Posix, to=Mixed),
    "E:/Source Tree/generated/q",
  )
  assert_true(ctx.resolve(b"/saved/q", from=Posix).text_mode)
  assert_eq(
    ctx.convert("/tools/end.", from=Posix, to=Mixed),
    "E:/tools/end\uF02E",
  )
  assert_eq(ctx.convert("/invalid", from=Posix, to=Mixed), "C:/rt/invalid")
  assert_eq(ctx.convert("/drives/e/dir", from=Posix, to=Mixed), "E:/dir")
  assert_eq(
    ctx.convert("/usr/bin/tool", from=Posix, to=Mixed),
    "C:/rt/bin/tool",
  )
}

///|
async test "profile initialization, byte-valued fields and replacement at capacity" {
  let t = Table::new("C:/msys", Msys2)
  ignore(t.insert(b"none / cygdrive binary,posix=0", system=true))
  ignore(t.insert(b"E:/Projects /projects", system=true))
  ignore(t.insert(b"F:/raw /\xff ntfs binary", system=true))
  t.automatic()
  let ctx = t.context()
  assert_eq(ctx.convert("/bin/sh", from=Posix, to=Mixed), "C:/msys/usr/bin/sh")
  assert_eq(ctx.convert("D:/folder", from=Windows, to=Posix), "/d/folder")
  assert_eq(
    ctx.convert("/PROJECTS/work", from=Posix, to=Mixed),
    "E:/Projects/work",
  )
  assert_eq(ctx.windows_to_posix_bytes("F:/raw/item"), b"/\xff/item")
  for i in 0..<(64 - t.rows.length()) {
    assert_true(
      t.insert(@utf8.encode("E:/m\{i} /m\{i} ntfs user"), system=true),
    )
  }
  assert_false(t.insert(b"E:/extra /extra ntfs binary", system=true))
  assert_true(t.insert(b"F:/updated /m0 ntfs text", system=false))
  assert_eq(t.context().convert("/m0", from=Posix, to=Mixed), "F:/updated")
  assert_eq(ctx.convert("/m0", from=Posix, to=Mixed), "C:/msys/m0")
}

///|
async test "same-name user and system rows keep both reverse aliases" {
  for profile in [@lib.Cygwin, Msys2] {
    let t = Table::new("C:/root", profile)
    ignore(t.insert(b"U:/user/long /both ntfs user", system=true))
    ignore(t.insert(b"S:/sys /both ntfs text", system=true))
    ignore(t.insert(b"/both/child /bind none bind", system=true))
    let ctx = t.context()
    let expected = if profile == Cygwin { "U:/user/long" } else { "S:/sys" }
    assert_eq(ctx.convert("/bind", from=Posix, to=Mixed), expected + "/child")
    assert_eq(ctx.convert("U:/user/long/x", from=Windows, to=Posix), "/both/x")
    assert_eq(ctx.convert("S:/sys/x", from=Windows, to=Posix), "/both/x")
  }
}
