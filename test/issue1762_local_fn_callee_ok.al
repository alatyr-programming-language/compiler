## Issue #1762 — a local holding a function value is still callable, inferred or annotated.
pick := fn(x : u64) -> u64 { x + 1 }
main := fn() -> u64 {
  f := pick
  g : fn(u64) -> u64 = pick
  f(g(pick(39)))
}
## expect: run 42
