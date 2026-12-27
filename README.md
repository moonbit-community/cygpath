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
paths. Installed and local filesystem lookups prefer an exact name, then a
regular `.exe` for a missing name. Live changes to the mount table require
starting another command.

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
| `-C CP` | Windows or mixed output in UTF-8 or a supported numeric [code page](https://github.com/moonbit-community/cygpath/blob/main/third_party/README.md) |
| `-M` | Report text or binary mode where known |
| `-l`, `-s`, `-d` | Look up stored spelling, retain an existing 8.3 name, or request Windows short output |
| `-W`, `-S`, `-F ID` | Query fixed Windows directories |
| `-h`, `-V`, `--` | Help, version or end of options |

A failed list produces no partial line. Empty Windows entries disappear on
conversion to POSIX. Empty POSIX entries become `.` in Windows lists. File
records honor CRLF, NUL termination and the 8,192-byte Cygwin input boundary.
Output uses LF. Records already converted remain available after a later error.

```sh
printf '%s\n' '-u D:/first' 'E:/two words' '-m /cygdrive/f/last' |
  moonx cli/cygpath -of-
```

## Library

Run `moon add cli/cygpath` and import `"cli/cygpath/lib" @cyg`. A single
immutable context can be reused across requests.

```moonbit
let ctx = @cyg.Context::new(root="C:/runtime")
let unix = ctx.convert("D:/build", from=Windows, to=Posix)
let names = ctx.convert_list("/bin:/lib", from=Posix, to=Mixed)
```

Use `convert_bytes` when the POSIX name may contain non-UTF-8 bytes. For
examples and signatures see [the library](https://mooncakes.io/docs/cli/cygpath/lib)
and [its tests](https://github.com/moonbit-community/cygpath/tree/main/lib).

## Limits

The model covers ordinary drive, UNC, list and mount conversion plus selected
`/dev` and `/proc` names. Resolving an incomplete network path may require a
host observation. Shell folders, creation or retrieval of stored short aliases,
full Cygwin symlinks, session mounts, device aliases, process-specific virtual
files, ANSI/OEM auto-selection, CP29001 and closing inherited handles require
capabilities outside this implementation. Use a numeric code page when the
target encoding matters. Fixed directories include the Windows and system
directories, Fonts, SysWOW64 and Resources on standard Windows installations.
See [behavior and verification](https://github.com/moonbit-community/cygpath/blob/main/docs/README.md).

## Upgrading

The maintained module is `cli/cygpath` starting at `0.3.0`.
`ZSeanYves/cygpath` is deprecated. Update scripts to `moonx cli/cygpath`
and replace the old dependency and import path with `cli/cygpath` and
`cli/cygpath/lib`. Pin `moonx cli/cygpath@0.3.0` for reproducible runs.

The library API changed. Pass a `String` to `convert` or a `BytesView` to
`convert_bytes`. Use `Mount::from_bytes` for raw fields, `Context::resolve`
for native lookup candidates and `bind_source` for a bind mount. Review
`ConversionError` matches. The CLI accepts `--root-local` as well as `-r`.
Help, usage and version text have changed.

[Apache-2.0](LICENSE) · [Third-party notices and data sources](https://github.com/moonbit-community/cygpath/blob/main/third_party/README.md)
