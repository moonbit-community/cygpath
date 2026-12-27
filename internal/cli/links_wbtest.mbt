///|
test "only complete nonempty link markers redirect inspection" {
  let cookie = b"!<symlink>"
  assert_false(link_cookie(cookie + b"\x00ignored"))
  assert_true(link_cookie(cookie + b"target\x00"))
  assert_true(link_cookie(cookie + b"\xff\xfet\x00"))
  assert_false(link_cookie(cookie + b"\xff\xfe\x00\x00"))
  assert_true(link_cookie(cookie + b"x".repeat(4096) + b"\x00"))
  assert_false(link_cookie(cookie + b"x".repeat(4097)))
  let clsid = b"L\x00\x00\x00\x01\x14\x02\x00\x00\x00\x00\x00\xc0\x00\x00\x00\x00\x00\x00F"
  let header = b"\x00".repeat(39) + b"\x01" + b"\x00".repeat(15)
  let ordinary = clsid + b"\x0c" + header
  let listed = clsid + b"\x0d" + header
  assert_true(shortcut(ordinary + b"\x01\x00X"))
  assert_true(shortcut(listed + b"\x02\x00ab\x01\x00X"))
  assert_false(shortcut(listed + b"\xff\xff"))
  assert_false(shortcut(ordinary + b"\x00\x00"))
  assert_false(shortcut(clsid + b"\x0e" + header + b"\x01\x00X"))
  for n in 0..<=77 {
    assert_false(shortcut((ordinary + b"\x01\x00X")[:n]))
  }
}

///|
async test "probing a possible file link leaves the stream cursor untouched" {
  let work = @fs.tmpdir(prefix="cygpath-links")
  defer @fs.remove(work, recursive=true)
  let file = work + "/input"
  let payload = b"C:/a\n".repeat(2048)
  @fs.write_binary(file, payload)
  guard open_read(file) is Open(input) else { fail("could not open fixture") }
  defer input.close()
  inspect_input(input, file)
  assert_eq(input.read_all(), payload)
}

///|
async test "stock network mappings reject custom mounts, forged targets and trailing data" {
  if !windows {
    return
  }
  let root = @fs.tmpdir(prefix="stock")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir(root + "/etc")
  let file = root + "/etc/hosts"
  let marker = system_etc_marker(
    system_root() + "\\System32\\drivers\\etc\\hosts",
  )
  @fs.write_binary(file, marker + b"trailing")
  assert_true(system_etc_link(root, file, "hosts") is None)
  @fs.write_binary(file, system_etc_marker("D:\\unrelated\\hosts"))
  assert_true(system_etc_link(root, file, "hosts") is None)
  @fs.write_binary(root + "/hosts", marker)
  assert_true(system_etc_link(root, root + "/hosts", "hosts") is None)
}
