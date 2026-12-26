## Issue #1839 — a struct literal through an alias of another module, `m::Node(a = 2, b = 11)`, builds the struct
## the alias stands for (Modules §4.1) and binds its fields by name (Types §9.3). `m::Node` is `Leaf`, whose
## order is `b, a`; module `n` declares a struct `Node`, and the root a struct `Tag`, of the order `a, b`.
## The literal took that other struct's field order and the read took `Leaf`'s: 2 for 11 on x86_64.
## spec: Modules §3, §4.1; Types §9.3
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
      output = "issue1839-qualified-alias-literal",
    ),
  ],
)
## expect: run 42
