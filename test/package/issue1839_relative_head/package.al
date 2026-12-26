## Issue #1839 — the head of `x::Node` is resolved from the module that writes it (Declarations §5): in `a`
## it is the child `a::x`, not the top-level `x`; in `geo::c`, `vec` is the sibling `geo::vec`. The struct
## `a::x::Node` lost to the alias `Node` of the top-level `x`, and `geo::vec`'s alias to the struct of `n`:
## 2 for 11, and 3 for 12 for the enum.
## spec: Declarations §5; Modules §2, §3, §4.1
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
      output = "issue1839-relative-head",
    ),
  ],
)
## expect: run 42
