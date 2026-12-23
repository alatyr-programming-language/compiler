## Issue #1529 — Grammar §2.2 (SYN-9): the lone `_` is not an identifier, only the wildcard pattern and the
## discard `_ := expr`. A projection target cannot be named `_`.
pair := fn() -> (u64, u64) { (40, 2) }
main := fn() -> u64 {
  (q, _) := pair()
  q + 2
}
## expect: reject "NOT AN IDENTIFIER" "at line 5"
