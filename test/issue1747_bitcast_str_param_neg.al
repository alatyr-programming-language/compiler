## Issue #1747 / Types §4.4 — a `str` parameter is two words; `bitcast(u64, s)` has no equal-width reading.
f := fn(s : str) -> u64 { unchecked bitcast(u64, s) }
main := fn() -> u64 { f("hi") }
## expect: reject "type mismatch at line 2"
