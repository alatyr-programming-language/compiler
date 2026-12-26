## Issue #1839 — a root type alias or brand named like a type of another module is the root's own. The bare
## name `Node` means the nearest declaration (Modules §3), and that binds `Node` to `Leaf` (Declarations
## §1.3), so `deref(p).b` reads `Leaf`'s first word, and a literal through an alias binds its fields by
## name (Types §9.3). Modules `m` and `n` each declare a struct `Node`, and a struct `Tag`
## with other layouts, and keep using their own.
##
## `Far := a::deep::Far` names a type by a path of three segments; such an alias had no layout.
##
## Before the fix the root's names were read with the layout of a type in `m` or `n`: 4 for 42. With one
## such module only; with two the program was refused as ambiguous.
## spec: Declarations §1.3; Modules §3, §4.1; Types §9.3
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
      output = "issue1839-root-alias-over-struct",
    ),
  ],
)
## expect: run 42
