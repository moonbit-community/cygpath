# Path conversion

Import `"cli/cygpath/lib" @cyg` in `moon.pkg`. The examples here use the
default package alias `@lib`. A context can serve many conversions.

```mbt check
///|
test "mapping a build directory" {
  let paths = @lib.Context::new(
    root="C:/cygwin64",
    mounts=[@lib.Mount::new("/out", "E:/build")],
    posix_cwd="/out/project",
  )
  assert_eq(
    paths.convert("../test", from=Posix, to=Mixed, absolute=true),
    "E:/build/test",
  )
  assert_eq(paths.convert("E:/build/src", from=Windows, to=Posix), "/out/src")
  assert_eq(
    paths.convert_list("D:/one;;E:/build/two", from=Windows, to=Posix),
    "/cygdrive/d/one:/out/two",
  )
}
```

`convert_bytes` accepts a single byte string. It can preserve POSIX bytes
that cannot appear in a MoonBit Unicode string.

```mbt check
///|
test "filename bytes" {
  let paths = @lib.Context::new(profile=Msys2)
  assert_eq(
    paths.convert_bytes(b"/d/\xff", from=Posix, to=Mixed),
    b"D:/\xef\x83\xbf",
  )
  assert_eq(paths.windows_to_posix_bytes("D:/\uF0FF"), b"/d/\xff")
}
```
