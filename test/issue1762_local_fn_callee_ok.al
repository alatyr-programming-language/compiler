## Issue #1762 — a local holding a function value is still callable, and a module function with no
## shadowing local is called as before.
pick := fn(x : u64) -> u64 { x + 1 }
main := fn() -> u64 {
  f := pick
  g : fn(u64) -> u64 = pick
  f(g(40))
}
## expect: run 42
