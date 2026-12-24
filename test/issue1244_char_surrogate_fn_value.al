## Issue #1244 — the code-point check of `char(n)` beside a function value: 0xD800 is a surrogate, so the
## conversion refuses it (Stdlib appendix §3.2) and the program does not reach its 7. The check fails through
## `panic` (exit 1) and not yet the specified `trap()`: #1427. The row is x86_64-scoped as
## `issue364_char_guard_ir` is, for the same reason.
anyc := fn(c : char) -> bool { true }
main := fn() -> u64 {
  mut n : u32 = 55295
  n = n + 1
  f := anyc
  if f(char(n)) { 7 } else { 8 }
}
## expect(x86_64): run 1
