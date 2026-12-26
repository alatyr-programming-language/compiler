## Issue #2276 / Type System §4.5 (MOD-3): `p` is a read-only pointer, so `p.h` is not a mutable place and a
## `ptr(mut H)` slot does not take it, whatever the binding `p` itself is.
H := struct { b : u64, c : u64 }
W := struct { z : u64, h : H }
put := fn(h : ptr(mut H)) -> u64 { deref(h).b = 40 ; 1 }
f := fn(p : ptr(W)) -> u64 { p.h.put() }
main := fn() -> u64 { w := W(z = 1, h = H(b = 4, c = 2)) ; r := f(ptr(w)) ; w.h.b + r }
## expect: reject "type mismatch" "at line 6"
