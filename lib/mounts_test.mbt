///|
test "reverse selection is profile-specific and component-bounded" {
  let rows = [
    @lib.Mount::new("/", "C:/env"),
    @lib.Mount::new("/bin", "C:/env/usr/bin"),
    @lib.Mount::new("/checkout", "D:/src"),
    @lib.Mount::new("/cache", "D:/src/generated/cache"),
  ]
  let cyg = @lib.Context::new(mounts=rows)
  let msys = @lib.Context::new(profile=Msys2, mounts=rows)
  rows.clear()
  assert_eq(
    cyg.convert("C:/env/usr/bin/tool", from=Windows, to=Posix),
    "/bin/tool",
  )
  assert_eq(
    msys.convert("C:/env/usr/bin/tool", from=Windows, to=Posix),
    "/usr/bin/tool",
  )
  assert_eq(
    msys.convert("D:/src/generated/cache", from=Windows, to=Posix),
    "/checkout/generated/cache",
  )
  assert_eq(
    cyg.convert("D:/src/generated/cache", from=Windows, to=Posix),
    "/cache",
  )
  assert_eq(cyg.convert("D:/src2", from=Windows, to=Posix), "/cygdrive/d/src2")
  assert_eq(
    cyg.convert("D:/src", from=Windows, to=Posix, unix_prefix=ProcCygdrive),
    "/checkout",
  )
  assert_eq(cyg.convert("/checkoutX", from=Posix, to=Mixed), "C:/env/checkoutX")
}

///|
test "case policy only affects the matched prefix" {
  let ctx = @lib.Context::new(mounts=[
    @lib.Mount::new("/Ä", "D:/ÄΣ", case=WindowsInsensitive),
    @lib.Mount::new("/Ascii", "E:/Éx", case=AsciiInsensitive),
  ])
  assert_eq(ctx.convert("d:/äσ/Keep", from=Windows, to=Posix), "/Ä/Keep")
  assert_eq(ctx.convert("D:/äς", from=Windows, to=Posix), "/cygdrive/d/äς")
  assert_eq(ctx.convert("/aSCII/Keep", from=Posix, to=Mixed), "E:/Éx/Keep")
  assert_eq(
    ctx.convert("E:/éx/x", from=Windows, to=Posix),
    "/cygdrive/e/éx/x",
  )
}

///|
test "invalid and overlapping configuration fails at construction" {
  for name in ["a", "/p/./q", "/p/../q", "/proc/sys", "/dev/null", "/dev/disk"] {
    let mount = Some(@lib.Mount::new(name, "C:/env")) catch { _ => None }
    assert_true(mount is None)
  }
  for name in ["relative", "C:relative", "//server", "//./device", "D:/a/../b"] {
    let mount = Some(@lib.Mount::new("/ok", name)) catch { _ => None }
    assert_true(mount is None)
  }
  for
    rows in [
      [@lib.Mount::new("/cygdrive/f", "F:/work")],
      [@lib.Mount::new("/repeat", "D:/1"), @lib.Mount::new("/repeat/", "D:/2")],
    ] {
    let ctx = Some(@lib.Context::new(mounts=rows)) catch { _ => None }
    assert_true(ctx is None)
  }
  let bad = Some(@lib.Context::new(drive_cwds={ "C": "D:/tmp" })) catch {
    _ => None
  }
  assert_true(bad is None)
}

///|
test "bind sources choose a mount before native parent traversal" {
  let env = @lib.Context::new(root="C:/root", mounts=[
    @lib.Mount::new("/src", "E:/tree/lib", text_mode=true, dos_names=true),
  ])
  let base = env.bind_source(b"/src/../obj")
  assert_eq(base.windows_name(), "E:\\tree\\obj")
  assert_true(base.text_mode && base.dos_names)
  let source = env.resolve(b"/src/file.", from=Posix)
  assert_eq(source.basename_bytes(), 5)
  assert_eq(source.windows_name(), "E:\\tree\\lib\\file\uF02E")
  assert_eq(source.windows_name(suffix=".exe"), "E:\\tree\\lib\\file..exe")
  let env = env.with_native_cwd("E:/tree/lib")
  assert_eq(
    env.convert("file", from=Posix, to=Mixed, absolute=true),
    "E:/tree/lib/file",
  )
}

///|
test "mount and prefix selection retains byte-valued components" {
  let ctx = @lib.Context::new(
    root="D:/root",
    mounts=[
      @lib.Mount::from_bytes(b"/\xff", b"E:/data"),
      @lib.Mount::new("/\uF0FF", "F:/literal"),
    ],
    drive_prefix_bytes=b"/drive\xff",
  )
  assert_eq(
    ctx.convert_bytes(b"/\xff/file", from=Posix, to=Mixed),
    b"E:/data/file",
  )
  assert_eq(
    ctx.convert("/\uF0FF/file", from=Posix, to=Mixed),
    "F:/literal/file",
  )
  assert_eq(ctx.windows_to_posix_bytes("E:/data/name"), b"/\xff/name")
  assert_eq(ctx.windows_to_posix_bytes("C:/work"), b"/drive\xff/c/work")
}

///|
test "deep absolute names do not consume call stack" {
  let ctx = @lib.Context::new(root="C:/env")
  let path = "/" + "a/".repeat(9000) + "../".repeat(9000) + "done"
  assert_eq(ctx.convert(path, from=Posix, to=Mixed), "C:/env/done")
}

///|
test "relative filesystem suffix is rendered before escaping edge dots" {
  let ctx = @lib.Context::new(mounts=[
    @lib.Mount::new("/tree", "E:/tree", case=WindowsInsensitive, dos_names=true),
  ])
  let file = ctx.resolve(b"/tree/plain.", from=Posix)
  assert_eq(file.relative_to("E:/TREE"), Some("plain\uF02E"))
  assert_eq(file.relative_to("E:/tree", suffix=".exe"), Some("plain..exe"))
  assert_true(file.relative_to("E:/tr") is None)
}

///|
/// The MSYS2 ancestry pass compares unrelated prefixes as equal. A generic
/// longest-prefix search picks a different entry for this mount table.
test "nested MSYS2 mounts preserve runtime ordering among unrelated aliases" {
  let entries = [
    @lib.Mount::new("/bin", "C:/runtime/usr/bin"),
    @lib.Mount::new("/src", "D:/workspace/tree"),
    @lib.Mount::new("/src/cache", "D:/workspace/remote"),
    @lib.Mount::new("/first", "D:/workspace/shared"),
    @lib.Mount::new("/second", "D:/workspace/shared"),
    @lib.Mount::new("/third", "D:/workspace/shared/other"),
    @lib.Mount::new("/Case", "D:/workspace/Fold"),
  ]
  let cyg = @lib.Context::new(root="C:/runtime", mounts=entries)
  let msys = @lib.Context::new(root="C:/runtime", profile=Msys2, mounts=entries)
  let path = "/src/cache/file"
  assert_eq(cyg.convert(path, from=Posix, to=Mixed), "D:/workspace/remote/file")
  assert_eq(
    msys.convert(path, from=Posix, to=Mixed),
    "D:/workspace/tree/cache/file",
  )
  assert_eq(
    msys.convert("D:/workspace/remote/file", from=Windows, to=Posix),
    path,
  )
}

///|
test "absolute drive operands share one mount rule across Windows spellings" {
  let ctx = @lib.Context::new(mounts=[
    @lib.Mount::new("/checkout", "D:/src", case=WindowsInsensitive),
  ])
  for
    path in [
      "d:\\SRC/Dir\\file.txt", "D:/sRc/Dir/file.txt", "D:/sRc/./Dir/file.txt", "D:/src//Dir/sub/../file.txt",
      "\\\\?\\D:\\SRC\\Dir\\file.txt",
    ] {
    assert_eq(ctx.windows_to_posix_bytes(path), b"/checkout/Dir/file.txt")
  }
  assert_eq(
    ctx.convert_list("d:\\SRC\\dir;d:\\src2\\leaf", from=Windows, to=Posix),
    "/checkout/dir:/cygdrive/d/src2/leaf",
  )
}

///|
test "a stored working directory keeps suffix and component boundaries intact" {
  let ctx = @lib.Context::new(
    windows_cwd="D:/work",
    drive_case=WindowsInsensitive,
  )
  let tool = ctx.resolve(b"d:/WORK/sub/hello", from=Windows)
  assert_eq(ctx.relative_name(tool, suffix=".exe"), Some("sub\\hello.exe"))
  assert_eq(ctx.relative_name(tool), tool.relative_to("D:/work"))
  assert_true(
    ctx.relative_name(ctx.resolve(b"D:/workspace/tmp", from=Windows)) is None,
  )
  assert_true(@lib.Context::new().relative_name(tool) is None)
}
