///|
/// The upstream file reader consumes 8192 translated bytes per record.
/// A pending CR must survive a host read boundary. A NUL ends the text,
/// but the rest of that record still counts toward the byte limit.
const RecordLimit = 8192

///|
priv struct Records {
  bytes : @buffer.Buffer
  mut cr : Bool
  mut line : Int32
}

///|
fn Records::new() -> Records {
  { bytes: @buffer.Buffer(), cr: false, line: 0, }
}

///|
fn Records::take(self : Records) -> Bytes {
  let raw = self.bytes.to_bytes()
  self.bytes.reset()
  self.line += 1
  if raw.find(b"\x00") is Some(end) {
    raw[:end].to_owned()
  } else {
    raw
  }
}

///|
fn Records::feed(self : Records, input : BytesView) -> Iter[Bytes] {
  let mut i = 0
  Iter(fn() {
    while i < input.length() {
      let b = input[i]
      if self.cr {
        self.cr = false
        if b != b'\n' {
          self.bytes.write_byte(b'\r')
          if self.bytes.length() == RecordLimit {
            return Some(self.take())
          }
        }
      }
      i += 1
      match b {
        b'\r' => self.cr = true
        b'\n' => return Some(self.take())
        _ => {
          self.bytes.write_byte(b)
          if self.bytes.length() == RecordLimit {
            return Some(self.take())
          }
        }
      }
    }
    None
  })
}

///|
fn Records::finish(self : Records) -> Bytes? {
  if self.cr {
    self.bytes.write_byte(b'\r')
    self.cr = false
  }
  if self.bytes.is_empty() {
    None
  } else {
    Some(self.take())
  }
}

///|
fn whitespace(b : Byte) -> Bool {
  b == 32 || b is (9..<=13)
}

///|
fn parse_record(raw : Bytes) -> Request raise CommandError {
  let mut end = 0
  while end < raw.length() && !whitespace(raw[end]) {
    end += 1
  }
  let token = @utf8.decode(raw[:end]) catch {
    _ => raise invalid("non-UTF-8 option name")
  }
  let tail = if end < raw.length() {
    while end < raw.length() && whitespace(raw[end]) {
      end += 1
    }
    Some(raw[end:])
  } else {
    None
  }
  parse([token], record=true, tail?)
}
