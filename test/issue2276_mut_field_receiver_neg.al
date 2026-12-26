## Issue #2276 / Type System §4.5 (MOD-3), Functions §3.1 — a field of an `in` parameter is no more mutable
## than the parameter, also where the call is a statement.
H := struct { b : u64, c : u64 }
W := struct { z : u64, h : H }
put := fn(h : ptr(mut H)) { deref(h).b = 40 }
f := fn(w : W) -> u64 {
  w.h.put()
  w.h.b
}
main := fn() -> u64 { f(W(z = 1, h = H(b = 4, c = 2))) }
## expect: reject "immutable binding" "at line 7"
