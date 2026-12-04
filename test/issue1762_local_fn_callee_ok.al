## Issue #1762 — still callable: a local holding a function value; the module function once a shadowing
## block-local's block has closed (Declarations §6.1); a method call `s.len()` beside a `len` local.
pick := fn(x : u64) -> u64 { x + 1 }
wrap := fn(x : u64) -> u64 { x }
main := fn() -> u64 {
  f := pick
  g : fn(u64) -> u64 = pick
  mut c : u64 = 1
  if c == 1 {
    pick : u64 = 5
    c = pick
  }
  wrap : u64 = 0
  s := "ab"
  len : usize = s.len()
  n := s.len()
  f(g(pick(39))) + u64(n - len) + wrap
}
## expect: run 42
