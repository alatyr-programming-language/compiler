## Issue #2156 / Functions §5.1, Modules §4.1 — a call that leaves out a default, through an alias of another
## module's function or by its path, binds the default. `m::f(6)` answered 6 for 9, and so did the alias.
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
      output = "issue2156-alias-cross-module-default",
    ),
  ],
)
## expect: run 42
