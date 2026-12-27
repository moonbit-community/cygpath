///|
/// GB18030-2000 alternates contiguous four-byte ranges, Windows GBK
/// mappings (FFFF), and isolated two-byte overrides.
fn gb18030(s : String) -> Bytes {
  let gbk = table(936).unwrap()
  let out = @buffer.Buffer(capacity=s.length())
  for c in s {
    let scalar = c.to_int()
    if scalar < 128 {
      out.write_byte(scalar.to_byte())
      continue
    }
    let offset = if scalar >= 65536 {
      189000 + scalar - 65536
    } else {
      let index = for lo = 0, hi = gb_ranges.length() / 4; lo + 1 < hi; {
        let m = (lo + hi) / 2
        if word(gb_ranges, m * 4) <= scalar {
          continue m, hi
        }
        continue lo, m
      } nobreak {
        lo
      }
      let base = word(gb_ranges, index * 4 + 2)
      if base == 65535 {
        emit(out, mapped(gbk, scalar))
        continue
      }
      if base >= 39420 {
        emit(out, base)
        continue
      }
      base + scalar - word(gb_ranges, index * 4)
    }
    out.write_byte((0x81 + offset / 12600).to_byte())
    out.write_byte((0x30 + offset / 1260 % 10).to_byte())
    out.write_byte((0x81 + offset / 10 % 126).to_byte())
    out.write_byte((0x30 + offset % 10).to_byte())
  }
  out.to_bytes()
}

///|
fn iscii(s : String, initial : Int32) -> Bytes {
  let out = @buffer.Buffer()
  let mut script = initial
  let mut virama = false
  for raw in s.code_units() {
    let unit = raw.to_int()
    let entry = if unit is (0x0901..<=0x0d6f) {
      word(indic, 2 * (unit - 0x0901))
    } else {
      0
    }
    if unit < 0xa0 {
      out.write_byte(unit.to_byte())
    } else if virama && unit is (0x200c | 0x200d) {
      out.write_byte(if unit == 0x200c { 0xe8 } else { 0xe9 })
    } else if entry == 0 {
      out.write_byte(b'?')
    } else {
      let next = (entry >> 8) & 15
      if next != script {
        out.write_byte(0xef)
        out.write_byte((0x40 + next).to_byte())
        script = next
      }
      out.write_byte(entry.to_byte())
      match entry >> 12 {
        1 => out.write_byte(0xe9)
        2 => out.write_byte(0xb8)
        3 => out.write_byte(0xbf)
        _ => ()
      }
    }
    virama = entry.to_byte() == 0xe8
  }
  out.to_bytes()
}
