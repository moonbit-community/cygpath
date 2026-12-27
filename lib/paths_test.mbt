///|
test "all drives and both profiles round trip canonical names" {
  for profile in [@lib.Cygwin, @lib.Msys2] {
    let ctx = @lib.Context::new(profile~)
    let prefix = if profile == Cygwin { "/cygdrive" } else { "" }
    for letter in "abcdefghijklmnopqrstuvwxyz" {
      let d = letter.to_string()
      for
        leaf in [
          "", "a.b", "space here/東京/😀", "δοκιμή/文", "CON/nul", "left /tail.",
        ] {
        let unix = "\{prefix}/\{d}/\{leaf}"
        let win = "\{d.to_upper()}:/\{leaf}"
        assert_eq(ctx.convert(win, from=Windows, to=Posix), unix)
        assert_eq(ctx.convert(unix, from=Posix, to=Mixed), win)
        let back = ctx.convert(unix, from=Posix, to=Windows)
        assert_eq(ctx.convert(back, from=Windows, to=Posix), unix)
      }
    }
  }
}

///|
test "lexical relatives and absolutes occupy different path spaces" {
  let ctx = @lib.Context::new(
    root="C:/env",
    posix_cwd="/work/src",
    windows_cwd="D:/here",
    drive_cwds={ "c": "C:/ignored" },
    mounts=[@lib.Mount::new("/work", "E:/source")],
  )
  assert_eq(ctx.convert("a//../b", from=Posix, to=Mixed), "a/../b")
  assert_eq(
    ctx.convert("../../bin/sh", from=Posix, to=Mixed, absolute=true),
    "C:/env/bin/sh",
  )
  assert_eq(
    ctx.convert("../a", from=Posix, to=Mixed, absolute=true),
    "E:/source/a",
  )
  assert_eq(ctx.convert("c:readme", from=Windows, to=Posix), "c:readme")
  assert_eq(
    ctx.convert("c:readme", from=Windows, to=Mixed, absolute=true),
    "C:/readme",
  )
  assert_eq(ctx.convert("c:readme", from=Posix, to=Mixed), "c\uF03Areadme")
  assert_eq(ctx.convert("\\logs", from=Windows, to=Posix), "/cygdrive/d/logs")
  assert_eq(
    ctx.convert("next", from=Windows, to=Mixed, absolute=true),
    "D:/here/next",
  )
  assert_eq(ctx.convert("/a//../b", from=Windows, to=Posix), "/a//../b")
  assert_eq(ctx.convert("/a//../b", from=Posix, to=Posix), "/b")
}

///|
test "UNC lookup normalizes only the candidate" {
  let ctx = @lib.Context::new(mounts=[@lib.Mount::new("/srv", "//lab/share")])
  for
    raw in [
      "\\\\lab\\share\\a", "//lab/b/../share/a", "\\\\?\\UNC\\lab\\share\\a", "\\??\\UNC\\lab\\share\\a",
    ] {
    assert_eq(ctx.convert(raw, from=Windows, to=Posix), "/srv/a")
  }
  assert_eq(
    ctx.convert("\\\\lab\\x\\..\\y", from=Windows, to=Posix),
    "//lab/x/../y",
  )
  assert_eq(
    ctx.convert("//lab//share", from=Posix, to=Windows),
    "\\\\lab\\share",
  )
  assert_eq(ctx.convert("//lab", from=Posix, to=Mixed), "//lab")
  assert_eq(ctx.convert("//", from=Posix, to=Mixed), "//")
  assert_eq(
    ctx
    .with_network_server("lab", present=true)
    .convert("//LAB/", from=Posix, to=Mixed, absolute=true),
    "//LAB",
  )
  assert_true(
    (Ok(ctx.convert("//lab/", from=Posix, to=Mixed, absolute=true)) catch {
      e => Err(e)
    })
    is Err(@lib.NetworkServerLookup("lab")),
  )
}

///|
test "component and automatic prefix limits count UTF-16 units" {
  let ctx = @lib.Context::new(posix_cwd="/cygdrive/f", windows_cwd="D:/cwd")
  let name = "名".repeat(252) + "😀"
  assert_eq(ctx.convert("d:/x/\{name}", from=Windows, to=Mixed), "D:/x/\{name}")
  assert_eq(
    ctx.convert("d:/x/\{name}a", from=Windows, to=Mixed),
    "//?/D:/x/\{name}a",
  )
  assert_true(
    (Ok(ctx.convert("C:/\{name}😀", from=Windows, to=Mixed)) catch {
      e => Err(e)
    })
    is Err(@lib.PathTooLong),
  )
  assert_eq(
    ctx.convert("//s/data/\{name}", from=Posix, to=Mixed),
    "//?/UNC/s/data/\{name}",
  )
  let deep = "d/".repeat(130) + "file"
  assert_eq(ctx.convert(deep, from=Posix, to=Mixed), "//?/F:/\{deep}")
  assert_true(
    (Ok(ctx.convert("C:/bad\u0000leaf", from=Windows, to=Posix)) catch {
      e => Err(e)
    })
    is Err(@lib.InvalidPath(_)),
  )
}

///|
test "cygdrive links, physical dev entries and virtual leaves" {
  let ctx = @lib.Context::new(
    drive_prefix="/media/vol",
    root="D:/base",
    nt_null=true,
    mounts=[@lib.Mount::new("/media", "E:/media")],
  )
  assert_eq(
    ctx.convert("/proc/cygdrive/../mnt", from=Posix, to=Mixed),
    "E:/media/mnt",
  )
  assert_eq(ctx.convert("/proc/cygdrive/c/one", from=Posix, to=Mixed), "C:/one")
  assert_eq(ctx.convert("/dev/tty", from=Posix, to=Windows), "/dev/tty")
  assert_eq(
    ctx.convert("/dev/ttyS128", from=Posix, to=Mixed),
    "D:/base/dev/ttyS128",
  )
  assert_eq(
    ctx.convert("/proc/version", from=Posix, to=Windows),
    "/proc/version",
  )
  assert_true(
    (Ok(ctx.convert("/proc/version/..", from=Posix, to=Mixed)) catch {
      e => Err(e)
    })
    is Err(@lib.NotDirectory),
  )
  assert_true(
    (Ok(ctx.convert("/proc/not-here", from=Posix, to=Mixed)) catch {
      e => Err(e)
    })
    is Err(@lib.PathNotFound),
  )
  assert_true(
    (Ok(ctx.convert("/dev/ttyS127", from=Posix, to=Mixed)) catch {
      e => Err(e)
    })
    is Err(@lib.UnsupportedNamespace(_)),
  )
  assert_eq(
    ctx.convert("/dev/null", from=Posix, to=Mixed),
    "//./GLOBALROOT/Device/Null",
  )
}

///|
test "list direction, empty entries and original error index" {
  let ctx = @lib.Context::new()
  assert_eq(
    ctx.convert_list(";C:/x;;D:/y;", from=Windows, to=Posix),
    "/cygdrive/c/x:/cygdrive/d/y",
  )
  assert_eq(
    ctx.convert_list(":/cygdrive/z/a::", from=Posix, to=Mixed),
    ".;Z:/a;.;.",
  )
  assert_eq(ctx.convert_list(":foo::bar:", from=Posix, to=Posix), ":foo::bar:")
  assert_eq(ctx.convert_list(";;", from=Windows, to=Mixed), ";;")
  assert_true(
    (Ok(ctx.convert_list("C:/ok;;\\bad;D:/later", from=Windows, to=Posix)) catch {
      e => Err(e)
    })
    is Err(@lib.ListEntryError(index=2, @lib.MissingContext(_))),
  )
}

///|
test "narrow filename escapes preserve byte identities" {
  let ctx = @lib.Context::new(mounts=[@lib.Mount::new("/\uF0FF", "D:/café")])
  assert_eq(
    ctx.convert("D:/caf\uF0C3\uF0A9/x", from=Windows, to=Posix),
    "/\uF0FF/x",
  )
  assert_eq(
    ctx.convert_bytes(
      b"/cygdrive/c/\xed\xa0\xbd\xed\xb8\x80",
      from=Posix,
      to=Mixed,
    ),
    b"C:/\xf0\x9f\x98\x80",
  )
  assert_true(
    (Ok(ctx.convert_bytes(b"\xed\xa0\xbd", from=Posix, to=Mixed)) catch {
      e => Err(e)
    })
    is Err(@lib.InvalidPath(_)),
  )
  assert_true(
    (Ok(ctx.convert("D:/\uF0FF", from=Windows, to=Posix)) catch { e => Err(e) })
    is Err(@lib.UnrepresentablePath(_)),
  )
  let raw = "/cygdrive/c/<>:\"?*|\t"
  let encoded = ctx.convert(raw, from=Posix, to=Mixed)
  assert_eq(encoded, "C:/\uF03C\uF03E\uF03A\uF022\uF03F\uF02A\uF07C\uF009")
  assert_eq(ctx.convert(encoded, from=Windows, to=Posix), raw)
}

///|
test "wide argument length, drive promotion and list prefixes remain distinct" {
  let ctx = @lib.Context::new(windows_cwd="F:/cwd")
  let leaf = "a".repeat(256)
  let ordinary = "abc" + leaf
  assert_eq(ctx.convert(ordinary, from=Windows, to=Posix), ordinary)
  assert_eq(
    ctx.windows_to_posix_bytes(ordinary),
    b"/cygdrive/f/" + b"a".repeat(256),
  )
  assert_eq(ctx.convert_list(ordinary, from=Windows, to=Posix), ordinary)
  let unc = "\\\\?\\UNC\\lab\\share\\name"
  assert_eq(ctx.convert(unc, from=Windows, to=Posix), "//lab/share/name")
  assert_eq(
    ctx.convert_list(unc, from=Windows, to=Posix),
    "//?/UNC/lab/share/name",
  )
  assert_eq(
    ctx.convert("F:doc", from=Windows, to=Mixed, absolute=true),
    "F:/doc",
  )
  assert_eq(ctx.convert("\\x", from=Windows, to=Mixed, absolute=true), "F:/x")
  assert_eq(ctx.convert("c:/a/.cfg", from=Windows, to=Mixed), "C:/a/.cfg")
}

///|
test "a Windows cwd is narrowed only for POSIX output" {
  let ctx = @lib.Context::new(windows_cwd="D:/\uF0FF")
  assert_eq(
    ctx.windows_to_posix_bytes("file", absolute=true),
    b"/cygdrive/d/\xff/file",
  )
  assert_eq(
    ctx.convert("file", from=Windows, to=Mixed, absolute=true),
    "D:/\uF0FF/file",
  )
  for dir in ["//server/share/..", "//server/../x", "///server/a", "//./x"] {
    let found = Some(@lib.Context::new(windows_cwd=dir)) catch { _ => None }
    assert_true(found is None)
  }
}

///|
test "invalid UTF-8 prefixes round trip as individual narrow filename bytes" {
  let ctx = @lib.Context::new()
  for i in 128..<256 {
    let name : Bytes = [i.to_byte()]
    let original = b"/cygdrive/g/" + name
    let win = ctx.convert_bytes(original, from=Posix, to=Windows)
    assert_eq(ctx.convert_bytes(win, from=Windows, to=Posix), original)
    let err = Some(ctx.convert_bytes(b"C:/" + name, from=Windows, to=Posix)) catch {
      @lib.InvalidPath(offset=3, ..) => None
      e => raise e
    }
    assert_true(err is None)
  }
  for
    tail in [b"\xc0\xaf", b"\xe0\x80", b"\xf0\x8f\x80\x80", b"\xf4\x90\x80\x80"] {
    let original = b"/cygdrive/g/" + tail
    let win = ctx.convert_bytes(original, from=Posix, to=Mixed)
    assert_eq(ctx.convert_bytes(win, from=Windows, to=Posix), original)
  }
}

///|
test "directory suffixes and virtual boundaries survive mount selection" {
  let ctx = @lib.Context::new(
    root="C:/runtime",
    posix_cwd="/proc",
    nt_null=false,
  )
  assert_eq(ctx.convert("C:/runtime/", from=Windows, to=Posix), "//")
  assert_eq(ctx.convert("C:/runtime/lib/.", from=Windows, to=Posix), "/lib/")
  assert_eq(
    ctx.convert("D:/a/../b/", from=Windows, to=Posix, unix_prefix=ProcCygdrive),
    "/proc/cygdrive/d/b/",
  )
  assert_eq(ctx.convert("version", from=Posix, to=Windows), "version")
  assert_eq(ctx.convert("/proc/net/", from=Posix, to=Windows), "/proc/net\\")
  assert_true(
    (Ok(ctx.convert("/dev/null", from=Posix, to=Windows)) catch { e => Err(e) })
    is Err(@lib.NoSuchDeviceOrAddress),
  )
  assert_true(
    (Ok(ctx.convert("/proc/version/.", from=Posix, to=Mixed)) catch {
      e => Err(e)
    })
    is Err(@lib.NotDirectory),
  )
  assert_true(
    (Ok(ctx.convert("/cygdrive/not-drive", from=Posix, to=Mixed)) catch {
      e => Err(e)
    })
    is Err(@lib.InvalidDrivePrefix),
  )
}

///|
test "an unrepresentable list result identifies the original member" {
  let ctx = @lib.Context::new()
  let result = Ok(
    ctx.convert_list(";C:/first;;D:/\uF0FF;E:/last", from=Windows, to=Posix),
  ) catch {
    e => Err(e)
  }
  assert_true(
    result is Err(@lib.ListEntryError(index=3, @lib.UnrepresentablePath(_))),
  )
}

///|
test "known process links use explicit cwd and installation before dot removal" {
  let ctx = @lib.Context::new(
    root="C:/runtime",
    posix_cwd="/cygdrive/d/work/sub",
  )
  assert_eq(
    ctx.convert("/proc/self/cwd/../src", from=Posix, to=Mixed),
    "D:/work/src",
  )
  assert_eq(
    ctx.convert("/proc/self/root/etc", from=Posix, to=Windows),
    "C:\\runtime\\etc",
  )
  assert_eq(
    ctx.convert("/proc/self/root/proc/cygdrive/e/log", from=Posix, to=Mixed),
    "E:/log",
  )
  let missing = @lib.Context::new(root="C:/runtime")
  let result = Ok(missing.convert("/proc/self/cwd", from=Posix, to=Windows)) catch {
    e => Err(e)
  }
  assert_true(result is Err(@lib.MissingContext(field="posix_cwd")))
}

///|
test "streaming POSIX output commits only fully converted paths" {
  let ctx = @lib.Context::new(root="C:/env")
  let sink = @buffer.Buffer()
  for
    path in [
      b"C:\\env\\bin", b"D:/a/../b/", b"c:/env/", b"\\\\srv\\share\\other",
    ] {
    let before = sink.to_bytes()
    let expected = ctx.convert_bytes(path, from=Windows, to=Posix)
    ctx.append_posix(sink, path, from=Windows)
    assert_eq(sink.to_bytes(), before + expected)
  }
  let committed = sink.to_bytes()
  for bad in [b"", b"C:/bad\x00name", b"D:/bad/\xff", b"//?/bad", b"relative"] {
    let rejected = try {
      ctx.append_posix(sink, bad, from=Windows, absolute=true)
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
    assert_eq(sink.to_bytes(), committed)
  }
}

///|
test "process traversal does not invent a PID or open a descriptor" {
  let ctx = @lib.Context::new(root="D:/runtime", posix_cwd="/cygdrive/c/work")
  for
    (name, expected) in [
      ("/proc/self/../version", "/proc/version"),
      ("/proc/self/../cygdrive/c", "C:/"),
      ("/proc/self/./cwd", "C:/work"),
      ("/proc/self/../../etc", "D:/runtime/etc"),
    ] {
    assert_eq(ctx.convert(name, from=Posix, to=Mixed), expected)
  }
  let dynamic = Ok(ctx.convert("/proc/self", from=Posix, to=Mixed)) catch {
    e => Err(e)
  }
  assert_true(dynamic is Err(@lib.UnsupportedNamespace(_)))
  let file = Ok(ctx.convert("/dev/stdin/../foo", from=Posix, to=Mixed)) catch {
    e => Err(e)
  }
  assert_true(file is Err(@lib.NotDirectory))
}
