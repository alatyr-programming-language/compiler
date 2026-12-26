## Issue #2156 / Functions §1.4, §5.1, Modules §4.1 — an alias of an overload set in another module. The argument
## types choose the function, and the call takes that function's defaults. `f(6)` did not link when another
## overload took one argument.
## spec: Functions §1.4, §5.1; Modules §4.1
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
      output = "issue2156-alias-overload-default",
    ),
  ],
)
## expect: run 42
