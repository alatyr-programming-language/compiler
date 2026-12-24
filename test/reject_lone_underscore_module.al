## Issue #1529 — Grammar §2.2 (SYN-9): the lone `_` is not an identifier, only the wildcard pattern and the
## discard `_ := expr`. A module holds declarations, and a discard is a statement.
_ := 5
main := fn() -> u64 { 42 }
## expect: reject "NOT AN IDENTIFIER" "at line 3"
