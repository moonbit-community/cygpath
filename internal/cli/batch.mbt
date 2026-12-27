///|
const ParallelLookups = 4

///|
const LookupWindow = 128

///|
/// Only overlap drive-local metadata lookups. Keep network resolution,
/// parent traversal, process devices and errors on the ordered path.
async fn Host::parallel_lookup(
  self : Host,
  name : BytesView,
  opts : Options,
) -> (Lookup, Bool)? {
  if self.files.kinds.length() < ScanAfter ||
    name.is_empty() ||
    name.find(b"..") is Some(_) {
    return None
  }
  guard self.conversion_source(name, opts) is Inspect(from, absolute~) else {
    return None
  }
  let entry = self.lookup(name, from) catch {
    @lib.ConversionError::_ => return None
    e => raise e
  }
  if entry.path.node == FileSystem &&
    entry.path.key is [b'A'..<=b'Z', b':', b'/', ..] {
    Some((entry, absolute))
  } else {
    None
  }
}

///|
/// Workers claim the next input before suspending. Only the caller emits
/// results, in input order, and a failure stops workers taking new inputs.
async fn Session::local_batch(
  self : Session,
  records : Records,
  chunk : Bytes,
) -> Unit {
  let opts = self.options
  let mut first_line = 0
  let pending : Array[(Lookup, Bool)] = []
  async fn drain() -> Unit {
    if pending.is_empty() {
      return
    }
    let n = pending.length()
    let host = self.host
    let output : FixedArray[Result[Bytes, Error]?] = FixedArray::make(n, None)
    let mut next = 0
    @async.with_task_group(group => {
      for _ in 0..<ParallelLookups.min(n) {
        group.spawn_bg(() => {
          while next < n {
            let i = next
            next += 1
            let (entry, absolute) = pending[i]
            let bytes = try {
              let name = host.entity(entry, ConvertName(absolute~))
              Ok(opts.finish(@utf8.encode(name), host.files))
            } catch {
              e => {
                next = n
                Err(e)
              }
            }
            output[i] = Some(bytes)
          }
        })
      }
    })
    for i, (entry, _) in pending {
      errdefer {
        records.line = first_line + i
      }
      let converted = output[i]
      self.operand(entry.name, converted?)
    }
    pending.clear()
  }
  for name in records.feed(chunk) {
    if self.host.parallel_lookup(name, opts) is Some(entry) {
      if pending.is_empty() {
        first_line = records.line
      }
      pending.push(entry)
      if pending.length() == LookupWindow {
        drain()
      }
    } else {
      drain()
      self.operand(name)
    }
  }
  drain()
}
