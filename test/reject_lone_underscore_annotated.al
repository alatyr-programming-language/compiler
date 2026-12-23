## Issue #1529 — Grammar §2.2 (SYN-9): the lone `_` is not an identifier, only the wildcard pattern and the
## discard `_ := expr`. A typed binding is not a discard, so it needs a name.
main := fn() -> u64 {
  _ : u64 = 5
  42
}
## expect: reject "NOT AN IDENTIFIER" "at line 4"
