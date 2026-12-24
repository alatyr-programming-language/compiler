## Issue #2285 / Declarations §6.1 (FN-15), Functions §3.1 — the alias `shl` names a function that takes a `str`,
## so a call with two integers is judged by its parameters, as for a function declared under that name (#1719).
## The built-in shift ran instead.
f := fn(s : str, n : u64) -> u64 { s.len + n }
shl := f
main := fn() -> u64 {
  a : u64 = 40
  shl(a, 2)
}
## expect: reject "type mismatch" "at line 8"
