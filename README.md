# cli/cygpath

Convert Windows, Cygwin and MSYS2 paths from the command line or a MoonBit
program. The CLI runs on Wasm through `moonx` and builds as a Native
executable. The conversion library has no filesystem access. Neither uses
a shell, a foreign binding or an installed `cygpath` executable.

On a machine with an older registry index, run `moonx cli/cygpath@latest -V`
once to refresh it. You can then omit the version selector.

```sh
moonx cli/cygpath -u 'C:\Users\Ada\file.txt'
# /cygdrive/c/Users/Ada/file.txt

moonx cli/cygpath -m --profile=msys2 /d/src
# D:/src

moonx cli/cygpath -w --root 'C:\cygwin64' /etc/fstab
# C:\cygwin64\etc\fstab

moonx cli/cygpath -up 'C:\bin;D:\tools'
# /cygdrive/c/bin:/cygdrive/d/tools
```

These examples use POSIX shell quoting. In a shell that automatically rewrites
arguments for Windows programs, disable that rewriting for the invocation.
For example, use `MSYS2_ARG_CONV_EXCL='*'` in [MSYS2](https://www.msys2.org/docs/filesystem-paths/).

## Choosing the path context

The default profile is Cygwin with `/cygdrive`. `--profile=msys2` uses
`/` for drive letters in an explicit or portable context. You can convert
drive paths and ordinary relative names without selecting an installation.

**Explicit mappings** work on every platform. Supply `--root` to map `/`,
`--mount POSIX WINDOWS` for each extra mapping and `--drive-prefix DIR`
for a custom drive prefix. These options and explicit working directories
select a fixed context, even when `CYGPATH_ROOT` is set. Root mappings
do not add aliases. A missing required mapping or cwd produces a diagnostic.

```sh
moonx cli/cygpath -am --root C:/runtime --mount /work D:/src \
  --posix-cwd /work/app ../tests
# D:/src/tests

moonx cli/cygpath -au --windows-cwd 'E:\src\app' '..\tests'
# /cygdrive/e/src/tests
```

Mount names are case-sensitive by default. `--mount-case PATH POLICY` accepts
`sensitive`, `ascii-insensitive` or `windows-insensitive`. Use `--from=posix`
or `--from=windows` for ambiguous input. `--drive-cwd X DIR` validates drive
metadata. A Windows drive-relative name converted with `-a --from=windows`
resolves from its drive root.

**On Windows** set `CYGPATH_ROOT` to the installed runtime directory in
PowerShell. Select the matching profile. The CLI checks the runtime DLL,
loads `etc/fstab` and automatic aliases, and uses the current directory.
Set `CYGPATH_USER` to a single filename to include its `etc/fstab.d` entry.

```powershell
$env:CYGPATH_ROOT = 'C:\cygwin64'
moonx cli/cygpath -w /usr/bin/sh
moonx cli/cygpath -M /etc/fstab

$env:CYGPATH_ROOT = 'C:\msys64'
moonx cli/cygpath --profile=msys2 -m /bin/sh
```

With no installation selected, Windows still supplies its cwd for native
paths. Installed and local filesystem lookups prefer an exact name, then an
`.exe` file for a missing name. Directory targets do not qualify. A dangling
file link can retain its `.exe` spelling. File input uses live opens. Name
conversion can share metadata within one argument list or one input read
of up to 64 KiB. Changes to the mount table require starting a new command.

**For large inputs**, run one process with `-f` or `-f -`. This amortizes
startup and installation discovery. To build the Native CLI from the same
sources, run `moon build --target native --release` and use
`_build/native/release/build/cygpath.exe`.

## Command reference

| Options | Effect |
| --- | --- |
| `-u`, `-w`, `-m` | POSIX (default), Windows or Windows with forward slashes |
| `-t TYPE` | Select `unix`, `windows`, `mixed` or `dos` |
| `-a`, `-U`, `-r` | Absolute output, `/proc/cygdrive` for unmapped drives, or an extended Windows prefix |
| `-p` | Convert a PATH list as one operand. Input delimiters are `;` for Windows and `:` for POSIX |
| `-f FILE`, `-f -` | Stream records from a file or stdin |
| `-o` | With `-f`, a leading option token changes the conversion for that record and subsequent plain names |
| `-i` | Skip empty names and suppress missing-operand usage |
| `-C CP` | Windows or mixed output in UTF-8, configured ANSI or OEM, or a supported numeric [code page](https://github.com/moonbit-community/cygpath/blob/main/third_party/README.md) |
| `-M` | Report text or binary mode where known |
| `-l`, `-s`, `-d` | Request long or verified 8.3 spelling with Windows output. `-d` selects short Windows output |
| `-W`, `-S`, `-F ID` | Query Windows, System32 or a supported numeric Shell folder |
| `-D`, `-O`, `-P`, `-H` | Desktop, Documents, Start Menu programs or the profile root |
| `-A` | Use the shared Desktop, Documents or programs folder |
| `-h`, `-V`, `--` | Help, version or end of options |

A failed list produces no partial line. Empty Windows entries disappear on
conversion to POSIX. Empty POSIX entries become `.` in Windows lists. File
records honor CRLF, NUL termination and the 8,192-byte Cygwin input boundary.
Output uses LF. Records already converted remain available after a later error.

```sh
printf '%s\n' '-u D:/first' 'E:/two words' '-m /cygdrive/f/last' |
  moonx cli/cygpath -of-
```

## Windows settings

For standard folder locations, the CLI uses the Windows system root and
profile variables, then checks that the directory exists. For redirected
folders set `CYGPATH_FOLDER_<decimal ID>` to the absolute directory, for
example `CYGPATH_FOLDER_5` for Documents. `CYGPATH_PROFILES` can override
the parent of `PUBLIC` for `-H`. The CLI never creates Shell folders.

For non-ASCII text with `-C ANSI` or `-C OEM`, set `CYGPATH_ANSI_CP` or
`CYGPATH_OEM_CP` to your system's numeric page. Selectors 1, 2 and 3 use
`CYGPATH_OEM_CP`, `CYGPATH_MAC_CP` and `CYGPATH_THREAD_CP` respectively.
Printable ASCII paths work without these overrides. For a fixed encoding
you can always select it directly, for example `-mC936`.

## Library

Run `moon add cli/cygpath` and import `"cli/cygpath/lib" @cyg`. A single
immutable context can be reused across requests.

```moonbit
let ctx = @cyg.Context::new(root="C:/runtime")
let unix = ctx.convert("D:/build", from=Windows, to=Posix)
let names = ctx.convert_list("/bin:/lib", from=Posix, to=Mixed)
```

Use `convert_bytes` when the POSIX name may contain non-UTF-8 bytes. For
high-volume POSIX output, `Context::append_posix` appends one name to an
existing byte buffer and leaves it unchanged on conversion failure.
`Context::relative_name` uses the context's normalized Windows working
directory. For examples and signatures see [the library](https://mooncakes.io/docs/cli/cygpath/lib)
and [its tests](https://github.com/moonbit-community/cygpath/tree/main/lib).

## Limits

The host adapter covers drive, UNC, list and mount conversion and selected
`/dev` and `/proc` names, including `/proc/self/cwd` and `/proc/self/root`.
A short name is returned only when its spelling is already valid or a
candidate resolves to the same file on disk. Disabled 8.3 names, custom
aliases and unsupported character sets can prevent verification.

Standard Cygwin links from `/etc` to Windows network databases are recognized
for display. The CLI cannot read the Windows system-file attribute, so
opening an ambiguous emulated link with `-f` reports a capability error.
Session mounts, arbitrary Shell and registry state, inherited handle
operations, process IDs, live descriptors, automatic code-page discovery
and CP29001 remain unsupported. The CLI reports a conversion error
for unsupported encodings.
See [behavior and verification](https://github.com/moonbit-community/cygpath/blob/main/docs/README.md).

## Upgrading

The maintained module is `cli/cygpath` starting at `0.3.0`.
`ZSeanYves/cygpath` is deprecated. Update scripts to `moonx cli/cygpath`
and replace the old dependency and import path with `cli/cygpath` and
`cli/cygpath/lib`. Pin `moonx cli/cygpath@0.4.0` for reproducible runs.

The library API changed. Pass a `String` to `convert` or a `BytesView` to
`convert_bytes`. Use `Mount::from_bytes` for raw fields, `Context::resolve`
for native lookup candidates and `bind_source` for a bind mount. Review
`ConversionError` matches. The CLI accepts `--root-local` as well as `-r`.
Help, usage and version text have changed.

[Apache-2.0](LICENSE) · [Third-party notices and data sources](https://github.com/moonbit-community/cygpath/blob/main/third_party/README.md)
