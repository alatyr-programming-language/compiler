## Issue #1762 — a local holding a function value is still callable, inferred or annotated.
pick := fn(x : u64) -> u64 { x + 1 }
main := fn() -> u64 {
  f := pick
  g : fn(u64) -> u64 = pick
  f(g(pick(39)))
}
## Accept-only: the aarch64 and riscv64 backends trap (133) on this shape on the parent too; the
## guarded fact is that `check` accepts it.
## expect: accept
