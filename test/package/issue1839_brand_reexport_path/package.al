## Issue #1839 — a re-exported brand constructed through the module that re-exports it (`k::Id(16)`, Modules §4.1),
## and one re-exported under a new name (`Key := n::Id`), are the brand of `n`. x86_64 only: a constructor written
## as a path or under a new name traps on aarch64, riscv64 and wasm.
## spec: Modules §4.1; Types §4.2, §4.4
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
      output = "issue1839-brand-reexport-path",
    ),
  ],
)
## expect: run 42
