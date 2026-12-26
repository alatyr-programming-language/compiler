## Issue #1839 — `(Node, Color, Via) := n` in `geo::c` is sugar for `Node := n::Node` and so on (Modules
## §4.1.1): it binds the names in `geo::c`, nearer than the aliases `Node`, `Color` and `Via` of its parent
## `geo` (Declarations §6.1). `n::Via` is an alias itself, followed in `n`.
## The names were read with the layout of `geo`'s types: 2 for 11, and 3 for 12 for the enum.
## spec: Declarations §6.1; Modules §3, §4.1, §4.1.1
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
      output = "issue1839-projection-over-alias",
    ),
  ],
)
## expect: run 42
