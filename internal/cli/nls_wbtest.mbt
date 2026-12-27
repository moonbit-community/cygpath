///|
/// Read the running system's wide-to-multibyte tables directly, independently
/// of the checked-in mapping data. This also exercises single-byte fallbacks
/// inside DBCS pages. Windows NLS stores words in little-endian order.
async test "Windows encodings agree with installed NLS files for BMP scalars" {
  if !windows {
    return
  }
  let dir = @env.get_env_var("SystemRoot").unwrap() + "/System32/"
  let text = StringBuilder()
  for i in 1..<65536 {
    if i is (0xd800..<=0xdfff) {
      continue
    }
    text.write_char(i.unsafe_to_char())
  }
  let input = text.to_string()
  let mut checked = 0
  for filename in @fs.readdir(dir) {
    guard filename.to_lower() is [.. "c_", .. digits, .. ".nls"] else {
      continue
    }
    let id = @string.parse_int(digits) catch { _ => continue }
    if id > 29000 {
      continue
    }
    let actual = @encoding.encode(input, id) catch {
      Unsupported => continue
      e => raise e
    }
    let data = @fs.read_binary(dir + filename)
    let size = data[4].to_int()
    assert_true(size == 1 || size == 2)
    let offset = data.length() - 65536 * size
    let mut at = 0
    for unit in input.code_units() {
      let i = offset + unit.to_int() * size
      if size == 2 && data[i + 1] > 0 {
        if actual.get(at) != Some(data[i + 1]) {
          fail(
            "CP\{id} U+\{unit.to_int().to_string(radix=16)} high byte mismatch",
          )
        }
        at += 1
      }
      if actual.get(at) != Some(data[i]) {
        fail("CP\{id} U+\{unit.to_int().to_string(radix=16)} low byte mismatch")
      }
      at += 1
    }
    assert_eq(at, actual.length())
    checked += 1
  }
  assert_true(checked >= 20)
  println("Compared \{checked} live Windows code pages")
}
