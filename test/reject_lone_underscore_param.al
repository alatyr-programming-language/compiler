## Issue #1529 — Grammar §2.2 (SYN-9): the lone `_` is not an identifier, only the wildcard pattern and the
## discard `_ := expr`. A parameter cannot be named `_`.
f := fn(_ : u64) -> u64 { 42 }
main := fn() -> u64 { f(1) }
## expect: reject "NOT AN IDENTIFIER" "at line 3"
