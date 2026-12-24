## Issue #2276 / Type System §4.5 (MOD-3) — the receiver is a field of a by-value parameter, a struct of
## sub-word and `f64` fields, or an enum: each is a place, passed by its address to a `ptr(R)` slot.
H := struct { b : u64, c : u64 }
W := struct { z : u64, h : H }
S := struct { b : u8, c : u32 }
F := struct { x : f64, n : u64 }
E := enum { A(u64), B }

get := fn(h : ptr(H)) -> u64 { deref(h).b + deref(h).c }
small := fn(s : ptr(S)) -> u64 { u64(deref(s).b) + u64(deref(s).c) }
half := fn(f : ptr(F)) -> u64 { if deref(f).x == 0.5 { deref(f).n } else { 1 } }
pay := fn(e : ptr(E)) -> u64 { match deref(e) { A(x) => x B => 1 } }

all := fn(w : W, s : S, f : F, e : E) -> u64 {
  if w.h.get() != 42 { return 1 }
  if s.small() != 42 { return 2 }
  if f.half() != 42 { return 3 }
  e.pay()
}

main := fn() -> u64 { all(W(z = 1, h = H(b = 40, c = 2)), S(b = 40, c = 2), F(x = 0.5, n = 42), E.A(42)) }
## expect: run 42
