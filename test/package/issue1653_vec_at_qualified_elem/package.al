## Issue #1653 — the explicit `alloc::vec::at(geo::S, ptr(v), 0)` over a module-qualified element type
## whose name the root also declares (with another layout) reads `geo::S`'s fields: 40 + 2 = 42
## (Stdlib appendix §6, Types §4.1: nominal types). x86_64 once answered 0 or 63.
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
      output = "issue1653-vec-at-qualified-elem",
    ),
  ],
)
## expect(x86_64): run 42
