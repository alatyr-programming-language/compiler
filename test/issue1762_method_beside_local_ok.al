## Issue #1762 — a method call `s.len()` names the function even beside a `len` local (Types §4.5).
main := fn() -> u64 {
  s := "ab"
  len : usize = s.len()
  n := s.len()
  u64(n - len) + 42
}
## expect: run 42
