///|
test "best-fit and per-code-unit replacement" {
  assert_eq(@encoding.encode("é€😀", 1252), b"\xe9\x80??")
  assert_eq(@encoding.encode("x\u202fy", 437), b"x\xffy")
  assert_eq(@encoding.encode("ソ\u3099", 932), b"\x83\\\x81J")
  assert_eq(@encoding.encode("한", 51949), b"\xc7\xd1")
  assert_eq(@encoding.encode("漢字", 20932), b"\xb4\xc1\xbb\xfa")
  assert_eq(@encoding.encode("中", 936), b"\xd6\xd0")
  assert_eq(@encoding.encode("A", 37), b"\xc1")
  assert_eq(@encoding.encode("Α", 38598), @encoding.encode("Α", 28598))
}

///|
test "GB18030-2000 byte ranges include supplementary planes" {
  assert_eq(
    @encoding.encode("\u0080€中", 54936),
    b"\x81\x30\x81\x30\xa2\xe3\xd6\xd0",
  )
  assert_eq(
    @encoding.encode("\u{10000}\u{10ffff}", 54936),
    b"\x90\x30\x81\x30\xe3\x32\x9a\x35",
  )
}

///|
test "designation and shift states do not leak across names" {
  assert_eq(@encoding.encode("Ж+Ж", 65000), b"+BBY-+-+BBY-")
  assert_eq(@encoding.encode("ｶ", 50220), b"\x1b$B%+\x1b(B")
  assert_eq(@encoding.encode("ｶ", 50221), b"\x1b(I6\x1b(B")
  assert_eq(@encoding.encode("ｶ", 50222), b"\x1b(J\x0e6\x1b(B")
  assert_eq(@encoding.encode("한A한", 50225), b"\x1b$)C\x0eGQ\x0fA\x0eGQ\x0f")
  assert_eq(@encoding.encode("中", 50227), b"\x1b$)A\x0eVP\x0f")
  assert_eq(@encoding.encode("万", 50229), b"\x1b$*H\x0e!&\x0f")
  assert_eq(@encoding.encode("中~A", 52936), b"~{VP~}~~A")
  assert_eq(@encoding.encode("ककক", 57002), b"\xb3\xb3\xefC\xb3")
  assert_eq(@encoding.encode("ক্‍", 57003), b"\xb3\xe8\xe9")
}

///|
test "lossy and unsupported code pages are explicit" {
  assert_eq(@encoding.encode("a€@discard", 55000), b"a\x1be")
  assert_eq(@encoding.encode("\uF05c", 42), b"\\")
  for (id, name) in [(42, "x"), (55001, "x"), (29001, "x"), (123456, "x")] {
    let result = Some(@encoding.encode(name, id)) catch { _ => None }
    assert_true(result is None)
  }
}
