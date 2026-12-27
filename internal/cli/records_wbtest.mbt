///|
test "all chunk boundaries preserve CRLF, NUL and final CR" {
  let raw = b"one\r\ntwo\rthree\n\na\x00\xff\nlast\r"
  for cut in 0..<=raw.length() {
    let batch = Records::new()
    let parts = batch.feed(raw[:cut]).collect()
    parts.append(batch.feed(raw[cut:]).collect())
    if batch.finish() is Some(tail) {
      parts.push(tail)
    }
    assert_eq(parts.map(s => s.to_owned()), [
      b"one", b"two\rthree", b"", b"a", b"last\r",
    ])
    assert_eq(batch.line, 5)
  }
}

///|
test "translated length limit and CR held across a full record" {
  let chunk = Bytes::make(8191, b'x')
  let rows = Records::new()
  assert_true(rows.feed(chunk + b"\r").collect().is_empty())
  assert_eq(rows.feed(b"\nabc\n").collect().map(s => s.to_owned()), [
    chunk, b"abc",
  ])
  assert_eq(rows.feed(chunk + b"y\n").collect().map(s => s.to_owned()), [
    chunk + b"y",
    b"",
  ])
  assert_true(rows.feed(chunk + b"\r").collect().is_empty())
  assert_eq(rows.feed(b"z\n").collect().map(s => s.to_owned()), [
    chunk + b"\r",
    b"z",
  ])
  assert_true(rows.finish() is None)
}

///|
test "short bundles and long selectors use the same value rules" {
  for flags in [["-amt=windows"], ["--type=mixed", "-aw"], ["-wa", "--mix"]] {
    let req = parse(["name", ..flags, "--", "-z"])
    assert_true(req.options.absolute && req.options.to is Mixed)
    assert_true(req.input is Arguments([b"name", b"-z"]))
  }
  let changed = parse_record(b"-pC1252m x") catch { _ => return }
  fail("numeric page consumed trailing flag in \{changed.options.absolute}")
}

///|
test "an option record keeps the entire tail as one filename" {
  let req = parse_record(b"-m \t/dir with spaces/\xff")
  assert_true(req.input is Arguments([b"/dir with spaces/\xff"]))
  assert_true(req.options.to is Mixed)
  let next = parse_record(b"-u C:/a")
  assert_true(next.options.to is Posix)
  assert_true(parse_page("4294968548") is Some(Legacy(1252)))
  assert_true(parse_page("0x4e4") is None)
  assert_true(number(" +0X24", radix=0) is Some(36))
  assert_true(number("08", radix=0) is None)
  assert_true(number("-2", radix=16, prefix=true) is Some(0xfffffffffffffffe))
}

///|
test "per-record options cannot redirect the stream or replace mounts" {
  for
    text in [
      b"--root=X:/ bad", b"--profile=msys2 C:/x", b"-f extra", b"-o name",
    ] {
    let rejected = try {
      ignore(parse_record(text))
      false
    } catch {
      Failure(_, _) => true
      _ => false
    }
    assert_true(rejected)
  }
}
