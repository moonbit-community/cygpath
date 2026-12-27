///|
/// Halfwidth kana in 50220 designate fullwidth characters, with independent
/// spacing marks for voiced and semi-voiced sounds.
let kana = "。「」、・ヲァィゥェォャュョッーアイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモヤユヨラリルレロワン゛゜"

///|
fn japanese(s : String, id : Int32) -> Bytes {
  let jis = table(20932).unwrap()
  let out = @buffer.Buffer()
  let ascii = b"\x1b(B"
  let mut active = ascii
  for unit in s.code_units() {
    let mut code = mapped(jis, unit.to_int())
    if id == 50220 && code is (0x8ea1..<=0x8edf) {
      code = mapped(jis, kana[code - 0x8ea1].to_int())
    }
    let designation = match code {
      0..<=0xff => ascii
      0x8ea1..<=0x8edf => if id == 50222 { b"\x1b(J\x0e" } else { b"\x1b(I" }
      _ if (code & 128) == 0 => b"\x1b$(D"
      _ => b"\x1b$B"
    }
    if active != designation {
      active = designation
      out.write_bytesview(active)
    }
    if code is (0x8ea1..<=0x8edf) {
      out.write_byte((code & 127).to_byte())
    } else if code < 256 {
      out.write_byte(code.to_byte())
    } else {
      emit(out, code & 0x7f7f)
    }
  }
  if active != ascii {
    out.write_bytesview(ascii)
  }
  out.to_bytes()
}

///|
/// Windows designates a set once, then switches between single and double
/// bytes with SO/SI. CNS can change planes while shifted.
fn shifted(s : String, id : Int32) -> Bytes {
  let data = table(
    match id {
      50225 => 50225
      50227 => 20936
      _ => 20000
    },
  ).unwrap()
  let out = @buffer.Buffer()
  let mut designation = b""
  let mut wide = false
  for unit in s.code_units() {
    let code = if id == 50229 && unit is (0xfa0c | 0xfa0d) {
      63
    } else {
      mapped(data, unit.to_int())
    }
    if code < 256 {
      if wide {
        out.write_byte(15)
        wide = false
      }
      out.write_byte(code.to_byte())
      continue
    }
    let next = match id {
      50225 => b"\x1b$)C"
      50227 => b"\x1b$)A"
      _ if (code & 128) == 0 => b"\x1b$*H"
      _ => b"\x1b$)G"
    }
    if next != designation {
      out.write_bytesview(next)
      designation = next
    }
    if !wide {
      out.write_byte(14)
      wide = true
    }
    emit(out, code & 0x7f7f)
  }
  if wide {
    out.write_byte(15)
  }
  out.to_bytes()
}

///|
fn hz(s : String) -> Bytes {
  let data = legacy(table(20936).unwrap(), s)
  let out = @buffer.Buffer()
  let mut wide = false
  for i = 0; i < data.length(); {
    let b = data[i]
    if wide != (b >= 128) {
      wide = !wide
      out.write_bytesview(if wide { b"~{" } else { b"~}" })
    }
    if wide {
      out.write_byte(b & 127)
      out.write_byte(data.get(i + 1).unwrap_or(0) & 127)
      continue i + 2
    }
    if b == b'~' {
      out.write_byte(b'~')
    }
    out.write_byte(b)
    continue i + 1
  }
  if wide {
    out.write_bytesview(b"~}")
  }
  out.to_bytes()
}
