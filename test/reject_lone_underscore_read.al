## Issue #1529 — Grammar §2.2 (SYN-9): the lone `_` is not an identifier, only the wildcard pattern and the
## discard `_ := expr`. Reading it after a discard is refused at the read.
main := fn() -> u64 {
  _ := u64(5)
  return _
}
## expect: reject "NOT AN IDENTIFIER" "at line 5"
