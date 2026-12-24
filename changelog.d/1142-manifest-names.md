- **A `Machine` variant takes its arguments by name** (#1142, Manifest appendix §3.1): `Machine.Linux(arch =
  Arch.x86_64, startup = Startup.raw)`, in any order, a component left out keeping its default. A name the
  variant does not have, a name given twice and a mix of the two forms are refused.
- **An artifact without `output` is named after the manifest binding** (#1143, TOOL-11): `app := Package(…)`
  builds `target/debug/app`, `libapp.a`, `libapp.so` or `app.o` by kind, and `app.test`; it was `a.out`.
- **`build` and `run` on a `Kind.source` package point at `alatyr check`** and exit 40 (#1147, Tooling §2.2);
  the refusal exited 42, a value a program may return. `alatyr test` now runs the tests of a `Kind.source`
  or `Kind.shared_lib` package.
