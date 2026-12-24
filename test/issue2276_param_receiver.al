## Issue #2276 / Type System §4.5 (MOD-3) — `h.get()` for `get(h : ptr(H))` passes the receiver's address, and
## a read-only slot does not need the place to be mutable. A by-value, an `in` and an `in out` parameter are
## places; `check` refused each of them with "type mismatch". `put` writes, so its receiver is the `in out` one.
## The receivers share three functions on purpose: the IR builder refuses this form (#2274).
H := struct { b : u64, c : u64 }
W := struct { a : u64, b : u64, c : u64, d : u64 }
Box := fn(T : type) -> type { struct { v : T, w : u64 } }

get := fn(h : ptr(H)) -> u64 { deref(h).b + deref(h).c }
add := fn(h : ptr(H), x : u64) -> u64 { deref(h).b + x }
put := fn(h : ptr(mut H), x : u64) -> u64 { deref(h).b = x ; deref(h).b + deref(h).c }
ends := fn(w : ptr(W)) -> u64 { deref(w).a + deref(w).d }
sum := fn(b : ptr(Box(u64))) -> u64 { deref(b).v + deref(b).w }
plain := fn(h : H) -> u64 { h.b + h.c }
id := fn(x : u64) -> u64 { x }

byval := fn(h : H, b : Box(u64)) -> u64 {
  r := h.get()
  if r != 42 { return 1 }
  mut s : u64 = 0
  s = h.get()
  if s != 42 { return 2 }
  if id(h.get()) != 42 { return 3 }
  if h.add(2) != 42 { return 4 }
  if h.plain() != 42 { return 5 }
  if b.sum() != 42 { return 6 }
  h.get()
}
read := fn(in w : W) -> u64 { return w.ends() }
write := fn(in out h : H) -> u64 {
  if h.get() != 6 { return 7 }
  h.put(40)
}

main := fn() -> u64 {
  mut m := H(b = 4, c = 2)
  r := byval(H(b = 40, c = 2), Box(u64)(v = 40, w = 2))
  if r != 42 { return r }
  if read(W(a = 40, b = 7, c = 8, d = 2)) != 42 { return 8 }
  if write(m) != 42 { return 9 }
  if m.b != 40 { return 10 }
  42
}
## expect: run 42
