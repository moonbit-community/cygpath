///|
/// Reset before writing. A short or failed host write must never replay a
/// successful prefix when the outer error handler flushes the batch.
priv struct Output {
  pending : @buffer.Buffer
}

///|
fn Output::new() -> Output {
  { pending: @buffer.Buffer(), }
}

///|
async fn Output::flush(self : Output) -> Unit {
  if self.pending.is_empty() {
    return
  }
  let bytes = self.pending.to_bytes()
  self.pending.reset()
  @stdio.stdout.write(bytes) catch {
    _ => raise fail_cli("output-write-error: cannot write \"stdout\"")
  }
}

///|
async fn Output::line(self : Output, bytes : BytesView) -> Unit {
  self.pending.write_bytesview(bytes)
  self.end_line()
}

///|
async fn Output::end_line(self : Output) -> Unit {
  self.pending.write_byte(10)
  if self.pending.length() >= 32768 {
    self.flush()
  }
}

///|
async fn Output::warning(self : Output, bytes : Bytes) -> Unit {
  self.flush()
  @stdio.stderr.write(bytes + b"\n") catch {
    _ => raise fail_cli("output-write-error: cannot write \"stderr\"")
  }
}

///|
fn replace_separators(s : Bytes) -> Bytes {
  if s.find(b"\\") is None {
    return s
  }
  Bytes::makei(s.length(), i => if s[i] == b'\\' { b'/' } else { s[i] })
}

///|
fn encode(value : Bytes, page : Page) -> Bytes raise CommandError {
  match page {
    Utf8 => value
    System(name) => {
      if value.iter().all(b => b >= 32 && b < 127) {
        return value
      }
      raise unsupported(
        "set CYGPATH_\{name}_CP to the Windows numeric code page for non-ASCII paths",
      )
    }
    Legacy(id) => {
      let string = @utf8.decode(value, ignore_bom=false) catch {
        _ => raise fail_cli("invalid Windows name")
      }
      @encoding.encode(string, id.reinterpret_as_int()) catch {
        Unsupported =>
          raise unsupported(
            "code page \{id} is not supported by the pure encoder",
          )
        Unterminated =>
          raise unsupported(
            "code page \{id} produced no terminated Windows name",
          )
        InvalidCharacter =>
          raise fail_cli("path cannot be encoded in code page \{id}")
      }
    }
  }
}

///|
/// The executable works on encoded bytes here. A DBCS trail byte can be a
/// backslash, and a best-fit conversion can create an extended prefix.
fn extended(name : Bytes, force : Bool) -> Bytes {
  if name.has_prefix(b"\\\\?\\UNC\\") {
    if force || name.length() >= 266 {
      return name
    }
    return b"\\\\" + name[8:].to_owned()
  }
  if name.has_prefix(b"\\\\?\\") {
    if force || name.length() >= 264 {
      return name
    }
    return name[4:].to_owned()
  }
  if !force {
    return name
  }
  if name.has_prefix(b"\\\\") {
    return b"\\\\?\\UNC\\" + name[2:].to_owned()
  }
  b"\\\\?\\" + name
}

///|
async fn Options::finish(
  self : Options,
  value : Bytes,
  files : FileProbes,
) -> Bytes {
  if self.to == Posix {
    return value
  }
  let bytes = encode(value, self.page)
  let named = match self.style {
    Long | Short =>
      files.lookup_spelling(bytes, short=self.style is Short, list=self.list)
    _ if self.list => bytes
    _ => extended(bytes, self.style is RootLocal)
  }
  if self.to == Mixed {
    replace_separators(named)
  } else {
    named
  }
}
