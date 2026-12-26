## Issue #2276 / Type System §4.5 (MOD-3) — the address passed is a `ptr(R)` of the receiver's own type: a
## struct of another name does not fit the slot.
H := struct { b : u64, c : u64 }
G := struct { b : u64, c : u64 }
get := fn(h : ptr(H)) -> u64 { deref(h).b + deref(h).c }
f := fn(g : G) -> u64 {
  g.get()
}
main := fn() -> u64 { f(G(b = 40, c = 2)) }
## expect: reject "type mismatch" "at line 7"
