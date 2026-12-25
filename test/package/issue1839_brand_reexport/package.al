## Issue #1839 — an alias of another module's brand (`Id := n::Id`) is that brand (Modules §4.1): as a parameter,
## a result, an annotated local, an operand of `<`, a constructor, a struct field, a pointee, and through a
## module `k` that re-exports it. The resolver answered "not a brand" for the alias, so these did not compile.
## spec: Modules §4.1, §4.1.1; Types §4.2, §4.4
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
      output = "issue1839-brand-reexport",
    ),
  ],
)
## expect: run 42
