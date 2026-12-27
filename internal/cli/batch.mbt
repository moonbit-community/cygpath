///|
/// Only overlap drive-local metadata lookups. Keep network resolution,
/// parent traversal, process devices and errors on the ordered path.
fn Host::parallel_name(self : Host, name : BytesView, opts : Options) -> Bool {
  if self.files.kinds.length() < ScanAfter ||
    name.is_empty() ||
    name.find(b"..") is Some(_) {
    return false
  }
  let (from, _) = opts.source(name)
  if !self.use_filesystem(name, from) {
    return false
  }
  let path = self.context.resolve(name, from~) catch { _ => return false }
  path.node == FileSystem && path.key is [b'A'..<=b'Z', b':', b'/', ..]
}

///|
const ParallelLookups = 8

///|
/// Observe task results in input order. A later failure cannot suppress a
/// preceding line, change its diagnostic or retain a borrowed input record.
async fn Session::local_batch(
  self : Session,
  records : Records,
  chunk : Bytes,
) -> Unit {
  let opts = self.options
  let pending : @deque.Deque[(Int32, BytesView, @async.Task[Bytes])] = @deque.Deque([],
  )
  async fn drain(keep : Int32) -> Unit {
    while pending.length() > keep {
      let (line, name, task) = pending.pop_front().unwrap()
      errdefer {
        records.line = line
      }
      self.operand(name, future=task)
    }
  }
  @async.with_task_group(group => {
    for name in records.feed(chunk) {
      let host = self.host
      if host.parallel_name(name, opts) {
        let task = group.spawn(
          () => host.convert(name, opts),
          allow_failure=true,
        )
        pending.push_back((records.line, name, task))
        drain(ParallelLookups - 1)
      } else {
        drain(0)
        self.operand(name)
      }
    }
    drain(0)
  })
}
