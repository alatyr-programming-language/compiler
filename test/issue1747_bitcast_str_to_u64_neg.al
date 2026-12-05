## Issue #1747 / Types §4.4 — `bitcast` needs equal bit-width: a two-word `str` is not a `u64`, and
## `unchecked` waives run-time checks, not this rule. The parent accepted it.
main := fn() -> u64 {
  s : str = "hello"
  unchecked bitcast(u64, s)
}
## expect: reject "type mismatch at line 5"
