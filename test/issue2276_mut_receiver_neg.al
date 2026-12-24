## Issue #2276 / Type System §4.5 (MOD-3), Functions §3.1 — a `ptr(mut H)` slot takes a mutable place, and an
## `in` parameter is not one. The refusal says so, where it said "type mismatch".
H := struct { b : u64, c : u64 }
put := fn(h : ptr(mut H)) -> u64 { deref(h).b = 40 ; deref(h).b + deref(h).c }
f := fn(h : H) -> u64 {
  h.put()
}
main := fn() -> u64 { k := H(b = 4, c = 2) ; f(k) }
## expect: reject "immutable binding" "at line 6"
