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
   canonical paths can skip rebuilding the component stack. An ASCII drive
   path that needs no cleaning still uses the ordered mount search. For
   POSIX output, `Context::append_posix` finishes validation before changing
   the caller's buffer. `Context::relative_name` reuses the Windows cwd
   normalized at context construction.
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
   write cannot replay a previously written prefix. Complete records borrow
   the current read. Only records crossing a boundary need a separate buffer.

## Windows file access

Name conversions share a bounded set of file types and verified spellings for
one argument list or one read of at most 64 KiB. Windows distinguishes a
[missing leaf and a missing path](https://learn.microsoft.com/en-us/windows/win32/debug/system-error-codes--0-499-).
The first can skip the parent query. For the second, the CLI checks the
parent and can rule out further children of an absent directory for that
interval. File input opens the live file. A mode query checks the leaf again
and can reuse the last physical parent.

After 12 uncached probes in one local directory, the CLI can take one
snapshot, including hidden entries. It charges 16 units per entry plus
its UTF-16 length. The budget is 65,536 units, or 2,048 for short stems
where a listing has less value. These weights bound both the number and
the total length of names. [Same-machine comparisons](https://github.com/moonbit-community/cygpath/actions/runs/52109923150)
included a background scan. Its additional work slowed some small-directory
conversions. A bounded scan keeps exact hits even when it stops early.
Only a complete listing can rule out a suffix. If enumeration fails, the
CLI falls back to individual queries.

Windows reports the [alternate name separately](https://learn.microsoft.com/en-us/windows/win32/api/minwinbase/ns-minwinbase-win32_find_dataw).
MoonBit directory entries expose the stored name, and NTFS allows
[custom short names](https://learn.microsoft.com/en-us/windows/win32/api/winbase/nf-winbase-setfileshortnamew).
For instance, [an NTFS experiment](https://github.com/moonbit-community/cygpath/actions/runs/52099082533)
assigned `OTHER.EXE` to `LONGER.EXE`. Only the long name appeared in the
listing, yet `OTHER` required `OTHER.exe`. Possible aliases, Unicode case
ambiguities and matching suffixes retain point lookups. A directory link
can also look like a file in a listing, so the executable check inspects
the candidate's type and follows links to distinguish directory targets.

During a run of missing names, the CLI can check both suffixes before
checking a plain filename. If Windows reports both leaves missing, the
requested spelling is correct whether the original file exists or not.
A possible suffix or an inconclusive query restores exact-name precedence.
This shortcut applies only to name conversion, never to opening an input
file or reading its mode.

For streams of ordinary Windows or mixed output, up to four
[MoonBit async](https://docs.moonbitlang.com/en/latest/language/async-experimental.html)
tasks share a window of at most 128 resolved drive paths. They can overlap
metadata reads. One writer consumes the results in input order and reports
the first failure with its original position. Network paths, parent
traversal, lists, mode queries and streams with per-record options stay
on the ordered path.

## Behavior choices

- The [Cygwin manual](https://cygwin.com/cygwin-ug-net/cygpath.html) defines
  the option vocabulary. The [wide path helper](https://github.com/cygwin/cygwin/blob/b11613e477c006b2ce0332463ed07f1118260e79/winsup/utils/wide_path.h)
  prepares individual Windows arguments differently from lists at 259 UTF-16
  units. `WindowsInput::Argument` requests that behavior. The library's
  default `Path` accepts ordinary Windows paths directly. `ListMember` retains
  narrow list semantics. [Directory output checks](https://github.com/moonbit-community/cygpath/actions/runs/52102117891)
  show why the CLI keeps the requested spelling for virtual directories.
  In `/proc/self/..`, resolving the parent needs no process identifier.
  Displaying `/proc/self` itself requires a Cygwin process.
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
  [Installed probes](https://github.com/moonbit-community/cygpath/actions/runs/52100483624)
  confirmed that an explicit `.exe` or `.lnk` blocks another `.exe`, while
  `.cmd` and `.dll` can still take the suffix.
  A plausible system-file link cookie or a read-only
  [Shell Link](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-shllink/c3376b21-0931-45e4-b2fc-a48ac0e60d15)
  can require file attributes unavailable to the MoonBit runtime. The CLI
  refuses to treat that link as a file of input records. Conventional symlinks
  and reparse points are subject to the host filesystem API. For display of
  the standard Cygwin `/etc` network databases, a complete UTF-16 link
  marker must match the independently constructed system path. Its contents
  never select an input file.
- [CSIDL values](https://learn.microsoft.com/en-us/windows/win32/shell/csidl)
  and [known folders](https://learn.microsoft.com/en-us/windows/win32/shell/knownfolderid)
  describe the default locations. Directories must exist. Supply a redirected
  path explicitly with `CYGPATH_FOLDER_<decimal ID>` or `CYGPATH_PROFILES`.
  A Shell object without a filesystem path can produce a warning and exit 0.
- [Short path lookup](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-getshortpathnamew)
  depends on stored aliases, and [8.3 name generation](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/ntifs/nf-ntifs-rtlgenerate8dot3name)
  can encounter collisions. The CLI tries conventional numbered candidates
  and the later UTF-16 collision tag described in [Tom Galvin's NTFS analysis](https://tomgalvin.uk/blog/gen/2015/06/09/filenames/).
  On the [NTFS test volume](https://github.com/moonbit-community/cygpath/actions/runs/52101289704)
  the short stem and extension omitted non-ASCII characters. The collision tag
  still uses the original UTF-16 name. A generated candidate must resolve to
  the same stored path. The CLI never creates aliases. Unknown spellings
  produce a capability error.
- [Windows code-page selectors](https://learn.microsoft.com/en-us/windows/win32/api/stringapiset/nf-stringapiset-widechartomultibyte)
  depend on machine or thread settings. For non-ASCII paths set the
  [corresponding numeric pages](../README.md#windows-settings). The Windows
  suite supplies the pages of its US test host. Some other selectors can
  lose data, as in [the CP29001 probe](https://github.com/moonbit-community/cygpath/actions/runs/52095679278)
  where the original returned only a newline. The CLI reports an explicit
  error for unsupported encodings.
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
moon fmt --check tools/verify.mbtx tools/windows.mbtx tools/bench.mbtx tools/bench_windows.mbtx tools/pack.mbtx
moon build --target wasm --release --deny-warn
moon build --target native --release --deny-warn
moon run --target wasm --deny-warn tools/verify.mbtx -- \
  _build/wasm/release/build/cygpath.wasm _build/native/release/build/cygpath.exe
moon package --list
```

The process checks validate status, stderr and raw output, including file
precedence, malformed input, encoding, paths with spaces, records split across
reads, and successful output preceding an error. A live pipe test waits for
each answer before sending the next request. On Windows it adds and removes
an executable between bursts of sibling lookups. Pass `cli/cygpath@0.4.1` to exercise the
published `moonx` command.

[CI](../.github/workflows/check.yml) checks Linux, Windows and macOS. Windows
additionally reads installed NLS files to compare legacy encodings across
nonzero BMP scalars. Two jobs install Cygwin and MSYS2 separately and compare
both executables with the corresponding official command in the same cwd.
Only the test harness launches that command. The custom fstab checks run
inside disposable CI installations. To run the default comparisons locally,
set `ORACLE_ROOT` and pass `cygwin` or `msys2` followed by the two build paths
to `tools/windows.mbtx`. Append `cli/cygpath@0.4.1` to include the published CLI.

## Measure file throughput

```sh
moon run --target wasm --deny-warn tools/bench.mbtx -- 100000 5 \
  _build/wasm/release/build/cygpath.wasm _build/native/release/build/cygpath.exe
```

For each workload the tool checks the entire output stream first. The median
includes process startup, file input, conversions and output to the null
device. Rows are records, so one list row represents several paths. Pass more
builds to run them against the same input. These figures measure repeated
offline batch conversion. Live Windows measurements use a separate command.

## Compare with installed Windows runtimes

Set `ORACLE_ROOT` to a Cygwin installation. For MSYS2 select its own root
and pass `msys2` as the first argument. Run from the module root after
building both release targets.

```sh
moon run --target wasm --deny-warn tools/bench_windows.mbtx -- cygwin \
  _build/wasm/release/build/cygpath.wasm _build/native/release/build/cygpath.exe \
  cli/cygpath@0.4.1
```

Omit the package argument to compare only the local builds. The test
measures the same sets of 1,200 lookups in directories with 2,400, 5,000 and
12,000 files, half source files and half executables. It also tests repeated
misses in a small set of names. All commands run in that directory with the
same input and locale. Each timed invocation must match the reference exit code,
stdout bytes and stderr bytes. A warm-up precedes rotating runs. The output
lists the median and sorted samples in microseconds, with 15 samples for one
argument and 7 for a batch. Timing includes program startup and redirected
I/O. Registry download and the harness reading back output are excluded.
Measure Native, direct Wasm with `moonrun`, and the installed package with
`moonx` separately. A runner's process and filesystem costs can change the
ranking, especially for small inputs.
