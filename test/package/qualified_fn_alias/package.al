## e2e / #1740, Modules §4.1 — `lower::b::run` calls `h()` through the named function alias
## `h := lower::a::a_helper` (`src/lower/b.al`); the alias is erased, so the call is `a_helper`'s: 42.
## aarch64 and riscv64 trapped with 133 and wasm with 134 (`undefined/builtin callee h`) until #1740.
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
      output = "qualified-fn-alias",
    ),
  ],
)
## expect: run 42
