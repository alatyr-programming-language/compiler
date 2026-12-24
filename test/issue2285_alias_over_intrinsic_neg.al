## Issue #2285, #1719 — a limit, not the rule: the alias `shl` names a function that does not take two integers.
## Declarations §6.1 (FN-15) lets such a call fall back to the prelude's shift. The compiler refuses it, as it does
## beside a function declared under a prelude name. Before #2285 the alias was ignored.
f := fn(s : str, n : u64) -> u64 { s.len + n }
shl := f
main := fn() -> u64 {
  a : u64 = 40
  shl(a, 2)
}
## expect: reject "type mismatch" "at line 8"
