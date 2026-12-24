## Issue #1529 — Grammar §2.2 (SYN-9): the lone `_` is not an identifier, only the wildcard pattern and the
## discard `_ := expr`. A loop variable cannot be named `_`.
main := fn() -> u64 {
  mut n : u64 = 0
  for _ in 0..3 { n = n + 14 }
  n
}
## expect: reject "NOT AN IDENTIFIER" "at line 5"
