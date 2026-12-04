## Issue #1762 — once a shadowing block-local's block has closed, the module function is callable again
## (Declarations §6.1), and a method call `s.len()` beside a `len` local still names the function.
pick := fn(x : u64) -> u64 { x + 1 }
main := fn() -> u64 {
  mut c : u64 = 1
  if c == 1 {
    pick : u64 = 5
    c = pick
  }
  s := "ab"
  len : usize = s.len()
  n := s.len()
  pick(36) + c + u64(n - len)
}
## expect: run 42
