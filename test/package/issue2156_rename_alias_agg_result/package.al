## Issue #2156 / Modules §4.1 — an alias that renames a function (`mk2 := m::mk`) is erased: `mk2()` is
## the call `m::mk()`, and its struct result has the layout `m::mk` declares, in two words (`S`) and in
## three (`W`). The result is read off a bound local and off the call itself, and passed on by value to
## another renamed function. Answers 10 + 1 + 21 + (2 * 3 * 4 - 24) + 10 = 42.
## `z := own` names a function of its own module; its terms, 4 + 7 + 8 - 19, add 0.
##
## Before the fix x86_64 crashed (139): the shared IR refused the caller ("callee is a value rather than
## a function declaration") and the legacy emitter read the struct result as a scalar. aarch64, riscv64
## and wasm answered 42: their front half resolves the alias (#1740).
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
      output = "issue2156-rename-alias-agg-result",
    ),
  ],
)
## expect: run 42
