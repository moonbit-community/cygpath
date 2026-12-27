# Working on cli/cygpath

Read [the user guide](README.md) and [conversion notes](docs/README.md) first.
Keep the root `main.mbt` as the `moonx cli/cygpath` entry point. Public types
and deterministic conversion belong in `lib/`. Keep I/O, environment
discovery and installation handling in `internal/cli`. Supply the host
context explicitly and keep Cygwin and MSYS2 policies separate.

Use pure MoonBit on Wasm and Native. Use standard runtime I/O. Do not introduce
custom FFI, native stubs, shell calls or a fallback to an installed cygpath.
Only tests may invoke a reference executable. Retain provenance and licenses
for numerical data. Do not copy Cygwin implementation code.

Separate MoonBit blocks with `///|` and keep new automation in `.mbtx` files.
For observable behavior add a library test or a process case as appropriate.
Run MoonBit commands serially. Run `moon check --target all --deny-warn`,
`moon test`, `moon test --target native --deny-warn`, `moon info` and `moon fmt`.
Review generated interfaces and run the relevant checks from
[the verification guide](docs/README.md). Publish only with `moon publish`
under the authorized namespace.
