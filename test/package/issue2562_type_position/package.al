## Issue #2562 — two modules each declare a generic `take`, and the type parameter of `pool`'s stands where
## `main`'s has its value. `main` names its own `take`, so its second argument is a value: checked, and of a
## type the shared IR knows.
app := Package(
  version = "0.1.0",
  source_dir = "src",
  target_dir = "target",
  targets = [
    Target(
      arch = Arch.x86_64,
      os = Os.linux,
      env = Env.gnu,
      container = Container.elf,
      kind = Kind.executable,
      output = "issue2562-type-position",
    ),
  ],
)
## expect: run 42
