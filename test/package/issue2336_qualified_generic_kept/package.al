## Issue #2336 / Modules §4.1, Functions §1.4 — a call that writes a module path calls that module's function.
## `z::id(v)` and `a::id(v)` take any type, so the receiver's type does not move them to `b::id`, whichever
## of the modules is declared last.
##
## Parent 3e5830a7 (x86_64): exit 91, `b::id` ran three times.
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
      output = "issue2336-qualified-generic-kept",
    ),
  ],
)
## expect: run 42
