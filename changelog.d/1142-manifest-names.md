- **A `Machine` variant takes its arguments by name** (#1142, Manifest appendix §3.1): `Machine.Linux(arch =
  Arch.x86_64, startup = Startup.raw)`, in any order, a component left out keeping its default. A name the
  variant does not have, a name given twice, an empty argument and a mix of the two forms are refused, and
  `alatyr fmt` keeps the names. Outside the manifest a named argument is refused, also for a value named
  `Machine` and inside a call of the program's own function `Package`.
- **An artifact without `output` is named after the manifest binding** (#1143, TOOL-11): `app := Package(…)`
  builds `target/debug/app`, `libapp.a`, `libapp.so` or `app.o` by kind, and `app.test`; it was `a.out`.
- **`build` and `run` on a `Kind.source` package point at `alatyr check`** and exit 40 (#1147, Tooling §2.2);
  the refusal exited 42, a value a program may return. `alatyr test` now runs the tests of a `Kind.source`
  or `Kind.shared_lib` package. An `output` under `Kind.source` is refused (Manifest appendix §3.2).
- **`run` on a `Kind.static_lib` or `Kind.object` package keeps the library's file**: the executable it runs
  goes to a temporary file; it used to be left under the library's name, where the next `build` failed.
