## Issue #1762 — a method call `s.len()` names the function even beside a `len` local (Types §4.5).
main := fn() -> u64 {
  s := "ab"
  len : usize = s.len()
  n := s.len()
  u64(n - len) + 42
}
## Accept-only: the aarch64 and riscv64 backends trap (133) on this shape on the parent too; the
## guarded fact is that `check` accepts it.
## expect: accept
