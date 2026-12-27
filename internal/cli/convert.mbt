///|
/// The outer grammar owns list delimiters. A backslash can change an
/// individual member's syntax only after that split.
fn Options::source(
  self : Options,
  name : BytesView,
) -> (@lib.InputSyntax, Bool) {
  if self.from is Some(syntax) {
    return (syntax, self.absolute)
  }
  if self.to == Posix && !self.mode {
    return (Windows, self.absolute)
  }
  let drive = name is [b'a'..<=b'z' | b'A'..<=b'Z', b':', ..]
  let backslash = name.find(b"\\") is Some(_)
  if !self.list &&
    drive &&
    !backslash &&
    (name.length() == 2 || (name[2] != b'/' && self.absolute)) {
    return (Posix, true)
  }
  if backslash || (!self.list && (drive || name.has_prefix(b"//?/"))) {
    let rooted = name.has_prefix(b"\\") && !name.has_prefix(b"\\\\")
    return (Windows, self.absolute || rooted)
  }
  (Posix, self.absolute)
}

///|
priv enum Route {
  Lexical(@lib.InputSyntax, absolute~ : Bool)
  Inspect(@lib.InputSyntax, absolute~ : Bool)
}

///|
fn Host::conversion_source(
  self : Host,
  name : BytesView,
  opts : Options,
) -> Route {
  let (from, absolute) = opts.source(name)
  // A drive-relative C:child must not probe an executable at C:\child.
  let relative = !absolute &&
    from == Windows &&
    name is [b'a'..<=b'z' | b'A'..<=b'Z', b':', .. tail] &&
    !(tail is [b'/' | b'\\', ..])
  if opts.to != Posix && !relative && self.use_filesystem(name, from) {
    Inspect(from, absolute~)
  } else {
    Lexical(from, absolute~)
  }
}

///|
async fn Host::one(self : Host, name : BytesView, opts : Options) -> Bytes {
  match self.conversion_source(name, opts) {
    Inspect(from, absolute~) =>
      @utf8.encode(self.entity(self.lookup(name, from), ConvertName(absolute~)))
    Lexical(from, absolute~) =>
      self.context.convert_bytes(
        name,
        from~,
        to=if opts.to == Posix { Posix } else { Windows },
        absolute~,
        unix_prefix=opts.prefix,
        windows_input=if opts.list { ListMember } else { Argument },
      )
  }
}

///|
async fn Host::convert(
  self : Host,
  operand : BytesView,
  opts : Options,
) -> Bytes {
  if !opts.list {
    return opts.finish(self.one(operand, opts), self.files)
  }
  let syntax = opts.from.unwrap_or(
    if opts.to == Posix {
      Windows
    } else {
      Posix
    },
  )
  let result = @buffer.Buffer(capacity=operand.length() + 32)
  let mut first = true
  for (_, name) in syntax.members(operand, to=opts.to) {
    if !first {
      result.write_byte(if opts.to == Posix { b':' } else { b';' })
    }
    first = false
    if name.is_empty() {
      continue
    }
    if opts.to == Posix {
      self.context.append_posix(
        result,
        name,
        from=syntax,
        absolute=opts.absolute,
        unix_prefix=opts.prefix,
        windows_input=ListMember,
      )
    } else {
      result.write_bytesview(self.one(name, opts))
    }
  }
  opts.finish(result.to_bytes(), self.files)
}

///|
priv struct Session {
  mut host : Host
  mut options : Options
  output : Output
}

///|
async fn Session::query_folder(
  self : Session,
  request : DirectoryRequest,
) -> Unit {
  guard request.lookup(self.options.to) is Some(path) else {
    self.output.warning(b"cygpath: failed to retrieve special folder path")
    return
  }
  let opts = {
    ..self.options,
    from: Some(@lib.InputSyntax::Windows),
    list: false,
    mode: false,
  }
  self.output.line(self.host.convert(@utf8.encode(path), opts))
}

///|
async fn Session::operand(
  self : Session,
  name : BytesView,
  converted? : Result[Bytes, Error],
) -> Unit {
  let mut pending = converted
  let opts = self.options
  if !opts.mode && name.is_empty() {
    if opts.ignore_empty {
      return
    }
    raise conversion_error(@lib.EmptyPath)
  }
  for ;; {
    try {
      if opts.mode {
        let (from, _) = opts.source(name)
        let mode = self.host.mode(name, from)
        self.output.line(
          name.to_owned() + (if mode { b": text" } else { b": binary" }),
        )
      } else if opts.to == Posix && !opts.list {
        self.host.context.append_posix(
          self.output.pending,
          name,
          from=opts.from.unwrap_or(Windows),
          absolute=opts.absolute,
          unix_prefix=opts.prefix,
          windows_input=Argument,
        )
        self.output.end_line()
      } else if pending is Some(result) {
        pending = None
        self.output.line(result.unwrap_or_error())
      } else {
        self.output.line(self.host.convert(name, opts))
      }
    } catch {
      @lib.NetworkServerLookup(server) => {
        self.host = self.host.observe_server(server)
        continue
      }
      @lib.ConversionError::_ as e => {
        if opts.mode && errno(e) is Some(reason) {
          self.output.warning(
            b"cygpath: file '" + name.to_owned() + @utf8.encode("' - \{reason}"),
          )
          return
        }
        if e is InvalidPath(_) {
          raise e
        }
        raise conversion_error(e, input=name, list=opts.list)
      }
      e => raise e
    }
    break
  }
}

///|
async fn Session::record(
  self : Session,
  raw : BytesView,
  per_record : Bool,
) -> Unit {
  if per_record && raw.has_prefix(b"-") {
    let req = parse_record(raw)
    self.options = req.options
    match req.input {
      Arguments(names) =>
        for name in names {
          self.operand(name)
        }
      Folder(request) => self.query_folder(request)
      File(_) => raise usage_error(false)
    }
  } else {
    self.operand(raw)
  }
}

///|
async fn Session::stream(
  self : Session,
  reader : &@io.BinaryReader,
  source : String,
  per_record : Bool,
) -> Unit {
  let records = Records::new()
  // read_into returns available bytes without waiting for a full batch.
  // A single 64 KiB read can share directory metadata across many siblings.
  let input = FixedArray::make(65536, b'\x00')
  try {
    while reader.read_into(input.mut_view()) is n && n > 0 {
      let chunk = Bytes::from_array(input[:n])
      let opts = self.options
      if !per_record &&
        !opts.mode &&
        !opts.list &&
        opts.to != Posix &&
        opts.style is Plain &&
        !(self.host.access is Offline) {
        self.local_batch(records, chunk)
      } else {
        for record in records.feed(chunk) {
          self.record(record, per_record)
        }
      }
      self.host.files.reset()
      self.output.flush()
    }
    if records.finish() is Some(record) {
      self.record(record, per_record)
    }
  } catch {
    @lib.InvalidPath(_) =>
      raise fail_cli(
        "invalid-encoding: invalid UTF-8 in \{source.escape()} at line \{records.line}",
      )
    @io.ReaderError::_ =>
      raise fail_cli("input-read-error: cannot read \{source.escape()}")
    e => raise e
  }
}
