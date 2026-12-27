# Conversion and verification

## Where a name changes

1. `main.mbt` passes argv to `internal/cli` and returns its status. The
   scanner handles value attachment and `--`. It resolves conflicts once,
   then produces one input source and one set of output options. In `-of`
   mode only the option token is parsed. Its remaining bytes form one
   operand, and a record cannot open another file or replace the mounts.
2. `lib/Context` validates and indexes mounts once. Each conversion classifies
   the root before joining a cwd or removing dot components. A normalized key
   selects the mount, while the original spelling remains available for an
   unmatched UNC path. Classifying prefixes separately follows the distinction
   between [Windows path forms](https://learn.microsoft.com/en-us/windows/win32/fileio/naming-a-file)
   and [Rust's prefix kinds](https://doc.rust-lang.org/std/path/enum.Prefix.html).
   Like [Go's lexical cleaner](https://go.dev/src/internal/filepathlite/path.go),
   canonical paths can skip rebuilding the component stack.
3. The CLI can inspect the resulting `NativePath` on Windows. It checks
   directories before cancelling them with `..` and appends an executable
   suffix before applying DOS filename escapes. The library never reads a file,
   environment variable or clock. Network observations produce new contexts.
4. Conversion keeps filename bytes intact until the requested representation
   requires decoding. Windows private-use escapes can denote individual bytes.
   A paired CESU-8 surrogate is combined, and isolated surrogates are rejected.
   Windows output counts UTF-16 units. The optional encoder processes one
   complete operand. Mixed output then replaces backslash bytes, including a
   double-byte encoding's trail byte, as [cygpath](https://github.com/cygwin/cygwin/blob/b11613e477c006b2ce0332463ed07f1118260e79/winsup/utils/cygpath.cc)
   does.
5. A file reader carries a pending CR across input chunks. NUL stops the
   record's visible name. The reader still counts its remaining bytes toward
   the record limit. A list is buffered until every member succeeds. Completed
   lines flush at a batch threshold, at input boundaries and on exit. A failed
   write cannot replay a previously written prefix.

## Behavior choices

- The [Cygwin manual](https://cygwin.com/cygwin-ug-net/cygpath.html) defines
  the option vocabulary. The [wide path helper](https://github.com/cygwin/cygwin/blob/b11613e477c006b2ce0332463ed07f1118260e79/winsup/utils/wide_path.h)
  prepares individual Windows arguments differently from lists at 259 UTF-16
  units. `WindowsInput::Argument` requests that behavior. The library's
  default `Path` accepts ordinary Windows paths directly. `ListMember` retains
  narrow list semantics.
- [Cygwin mounts](https://cygwin.com/cygwin-ug-net/using.html) and
  [MSYS2 paths](https://www.msys2.org/docs/filesystem-paths/) have different
  conventions. Cygwin prefers the longest matching native prefix on reverse
  conversion. [MSYS2](https://github.com/msys2/msys2-runtime/blob/c770e1b9fa537fff9287c1fd40ebc84ac498fcb6/winsup/cygwin/mount.cc#L1382-L1486)
  ranks the length of the resulting POSIX spelling. Its forward ordering has
  a separate ancestor comparison. The placement of equal keys can affect a
  nested mount, so that step uses the [newlib partition order](../third_party/README.md)
  on indices. Both directions scan preordered arrays. At most 64 entries are
  loaded from an installation.
- Explicit mappings are deterministic, including case policies. On Windows,
  `CYGPATH_ROOT` enables the installation snapshot. Local and installed hosts
  can observe native links. Directory traversal, suffix selection and DOS
  escaping follow the [Cygwin path rules](https://github.com/cygwin/cygwin/blob/b11613e477c006b2ce0332463ed07f1118260e79/winsup/cygwin/path.cc).
  A plausible system-file link cookie or a read-only
  [Shell Link](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-shllink/c3376b21-0931-45e4-b2fc-a48ac0e60d15)
  can require file attributes unavailable to the MoonBit runtime. The CLI
  refuses to treat that link as a file of input records. Conventional symlinks
  and reparse points are subject to the host filesystem API.
- The executable always writes LF. Cygwin can translate redirected output
  on a text mount. Active session mounts, arbitrary Shell and registry queries,
  and runtime-specific devices are outside the portable model. The Windows
  tests sample installed behavior. They do not establish full runtime parity.

## Reproduce the checks

Use a current MoonBit toolchain with the core async packages and a working
Native compiler. Run commands serially from the module root.

```sh
moon check --target all --deny-warn
moon test --deny-warn
moon test --target native --deny-warn
moon info
moon fmt --check
moon fmt --check tools/verify.mbtx tools/windows.mbtx tools/bench.mbtx tools/pack.mbtx
moon build --target wasm --release --deny-warn
moon build --target native --release --deny-warn
moon run --target wasm --deny-warn tools/verify.mbtx -- \
  _build/wasm/release/build/cygpath.wasm _build/native/release/build/cygpath.exe
moon package --list
```

The process checks validate status, stderr and raw output, including file
precedence, malformed input, encoding, paths with spaces, records split across
reads, and successful output preceding an error. Pass `cli/cygpath@0.3.0`
instead of local artifacts to exercise the published `moonx` command.

[CI](../.github/workflows/check.yml) checks Linux, Windows and macOS. Windows
additionally reads installed NLS files to compare legacy encodings across
nonzero BMP scalars. Two jobs install Cygwin and MSYS2 separately and compare
both executables with the corresponding official command in the same cwd.
Only the test harness launches that command. The custom fstab checks run
inside disposable CI installations. To run the default comparisons locally,
set `ORACLE_ROOT` and pass `cygwin` or `msys2` followed by the two build paths
to `tools/windows.mbtx`.

## Measure file throughput

```sh
moon run --target wasm --deny-warn tools/bench.mbtx -- 100000 5 \
  _build/wasm/release/build/cygpath.wasm _build/native/release/build/cygpath.exe
```

For each workload the tool checks the entire output stream first. The median
includes process startup, file input, conversions and output to the null
device. Rows are records, so one list row represents several paths. Pass more
builds to run them against the same input. These figures measure repeated
offline batch conversion. A cold registry download or live Windows filesystem
lookup has different costs.
