## Issue #2276 / Type System §4.5 (MOD-3), Modules §2 — the receiver's type is another module's, spelled by
## its path in the parameter and by its bare name in the method. `body` declares an `H` of its own, laid out
## the other way round. Each receiver fits the method of its own module only.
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
      output = "issue2276-foreign-type-receiver",
    ),
  ],
)
## expect: run 42
