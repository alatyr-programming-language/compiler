## Issue #2214 — a projection on the line after a declaration without a body. A newline separates two
## declarations (Grammar §2.6), so the `(` of `(a, b) := m` does not continue the result type `i64` or
## `ptr(mut bits8)` above it: 20 + 2 + 15 + 5 = 42.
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
      output = "issue2214-projection",
    ),
  ],
)
## spec: Grammar §2.6, §3.11; Modules §4.1.1
## expect: run 42
