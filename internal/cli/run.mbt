///|
async fn execute(args : ArrayView[String], output : Output) -> Unit {
  let req = parse(args)
  let session = Session::{
    host: open_host(req.config),
    options: req.options,
    output,
  }
  match req.input {
    Arguments(names) =>
      for name in names {
        session.operand(name)
      }
    Folder(request) => session.query_folder(request)
    File("-", options~) => session.stream(@stdio.stdin, "stdin", options)
    File(path, options~) =>
      if session.host.open_input(path) is Some(file) {
        defer file.close()
        session.stream(file, path, options)
      }
  }
}

///|
async fn invoke(args : ArrayView[String], output : Output) -> Unit {
  execute(args, output) catch {
    Stop(message) =>
      if !message.is_empty() {
        output.line(@utf8.encode(message))
      }
    e => raise e
  }
}

///|
/// Diagnostics are best-effort after a failure. A failed flush takes
/// precedence over a later conversion error for the same output batch.
pub async fn run(args : ArrayView[String]) -> Int32 noraise {
  let output = Output::new()
  let mut error = try {
    invoke(args, output)
    None
  } catch {
    e => Some(e)
  }
  output.flush() catch {
    e => error = Some(e)
  }
  guard error is Some(e) else { return 0 }
  let diagnostic = match e {
    CommandError::_ as e => e
    @lib.ConversionError::_ as e => conversion_error(e)
    @os_error.OsError(_, context~, ..) => fail_cli("I/O error: \{context}")
    _ => fail_cli("unexpected runtime failure: \{e}")
  }
  guard diagnostic is Failure(status, message) else { return 0 }
  @stdio.stderr.write(message + b"\n") catch {
    _ => ()
  }
  status
}
