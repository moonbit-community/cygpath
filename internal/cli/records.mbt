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
/// Complete records borrow their input until the reader consumes the chunk.
/// Only a record that spans chunks needs to be reassembled.
fn Records::take(self : Records, tail : BytesView) -> BytesView {
  let raw = if self.bytes.is_empty() {
    tail
  } else {
    self.bytes.write_bytesview(tail)
    let record = self.bytes.to_bytes()
    self.bytes.reset()
    record[:]
  }
  self.line += 1
  if raw.find(b"\x00") is Some(end) {
    raw[:end]
  } else {
    raw
  }
}

///|
fn Records::feed(self : Records, input : BytesView) -> Iter[BytesView] {
  let mut i = 0
  Iter(fn() {
    if i == input.length() {
      return None
    }
    if self.cr {
      self.cr = false
      if input[i] != b'\n' {
        self.bytes.write_byte(b'\r')
        if self.bytes.length() == RecordLimit {
          return Some(self.take(b""))
        }
      }
    }
    let start = i
    let capacity = RecordLimit - self.bytes.length()
    let limit = i + capacity.min(input.length() - i)
    while i < limit && input[i] != b'\n' {
      i += 1
    }
    // A CR at the limit still forms a single newline with a following LF.
    let cr = i > start && input[i - 1] == b'\r'
    if i < input.length() && input[i] == b'\n' && (i < limit || cr) {
      let end = if cr { i - 1 } else { i }
      i += 1
      return Some(self.take(input[start:end]))
    }
    if i == input.length() && cr {
      self.cr = true
      self.bytes.write_bytesview(input[start:i - 1])
    } else if i - start == capacity {
      return Some(self.take(input[start:i]))
    } else {
      self.bytes.write_bytesview(input[start:i])
    }
    None
  })
}

///|
fn Records::finish(self : Records) -> BytesView? {
  if self.cr {
    self.bytes.write_byte(b'\r')
    self.cr = false
  }
  if self.bytes.is_empty() {
    None
  } else {
    Some(self.take(b""))
  }
}

///|
fn whitespace(b : Byte) -> Bool {
  b == 32 || b is (9..<=13)
}

///|
fn parse_record(raw : BytesView) -> Request raise CommandError {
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
