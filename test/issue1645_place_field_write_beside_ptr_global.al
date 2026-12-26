## e2e / #1645 — a whole struct or enum written into a field of an `in out` parameter reaches the
## caller's place (Functions §2.1), in a function that also takes a module global's address.
mut G : u64 = 0
I := struct { a : u64, b : u64 }
S := struct { i : I, n : u64 }
E := enum { A, B(u64) }
T := struct { e : E, n : u64 }
put_struct := fn(in out p : S) {
  g := ptr(G)
  p.i = I(a = 40, b = 2)
}
put_enum := fn(in out p : T) {
  g := ptr(G)
  p.e = E.B(42)
}
main := fn() -> u64 {
  mut s := S(i = I(a = 1, b = 1), n = 7)
  put_struct(s)
  if s.i.a + s.i.b != 42 or s.n != 7 { return 1 }
  mut t := T(e = E.A, n = 7)
  put_enum(t)
  if t.n != 7 { return 2 }
  match t.e { E.B(v) => { return v }; E.A => { return 3 } }
}
## expect: run 42
