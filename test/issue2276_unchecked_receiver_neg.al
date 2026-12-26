## Issue #2276 / Type System §4.5 (MOD-3): `unchecked w` is a value, not a place of a parameter, so it does not
## fill a `ptr(H)` slot by its address. x86_64 has no storage for it (139 when it was let through).
H := struct { b : u64, c : u64 }
W := struct { z : u64, h : H }
get := fn(h : ptr(H)) -> u64 { deref(h).b + deref(h).c }
f := fn(w : H) -> u64 { (unchecked w).get() }
main := fn() -> u64 { f(H(b = 40, c = 2)) }
## expect: reject "type mismatch" "at line 6"
