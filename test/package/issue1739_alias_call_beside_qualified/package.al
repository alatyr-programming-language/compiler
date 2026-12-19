## e2e / #1739, Modules §4.1 — the root module declares a function import alias, `t2 := m::two`,
## and `main` calls through it beside a qualified call to the same module, `m::mk() * t2()`. The
## alias names the same function as its path, so `t2()` is `m::two()` on every backend, and it
## does not change how the qualified call resolves: 21 * 2 = 42.
## Parent `34829c44` (omen): x86_64 42; aarch64 and riscv64 trap with 133 and wasm with 134
## (`undefined/builtin callee t2`). The twins resolve the alias since #1740.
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
      output = "issue1739-alias-call-beside-qualified",
    ),
  ],
)
## expect: run 42
