## #1992, #1790 — a `mut` module global of a struct with fields narrower than a word is one place, whoever
## reaches it (Types §6.1, Memory §1.6): a store through a pointer is what the next direct read sees, a
## direct store is what a read through a pointer sees, and the neighbours of the stored field keep their
## values.
## expect: run 42
S := struct { a : u8, b : u8, c : u16, d : u32 }
mut G : S = S(a = 1, b = 2, c = 3, d = 4)
arrow := fn(p : ptr(mut S), v : u8) { p.b = v }
through := fn(p : ptr(mut S), v : u16) { deref(p).c = v }
seen := fn(p : ptr(S)) -> u64 { u64(p.a) + u64(deref(p).b) * 10 + u64(p.c) * 100 + u64(p.d) * 1000 }
direct := fn(v : u8) { G.a = v; G.d = 6 }
more := fn() { G.b = 9; G.c = 9 }
wide := fn() { G.a = 250; G.b = 251; G.c = 65000; G.d = 4000000000 }
copied := fn(s : S) -> u64 { u64(s.a) + u64(s.b) + u64(s.c) + u64(s.d) }
main := fn() -> i32 {
  if G.a != 1 or G.b != 2 or G.c != 3 or G.d != 4 { return 1 }
  arrow(ptr(mut G), 7)
  if G.a != 1 or G.b != 7 or G.c != 3 or G.d != 4 { return 2 }
  through(ptr(mut G), 8)
  if G.b != 7 or G.c != 8 or G.d != 4 { return 3 }
  direct(5)
  if seen(ptr(G)) != 5 + 70 + 800 + 6000 { return 4 }
  more()
  if G.a != 5 or G.b != 9 or G.c != 9 or G.d != 6 { return 5 }
  t := G
  if t.a != 5 or t.b != 9 or t.c != 9 or t.d != 6 { return 6 }
  if copied(G) != 29 { return 7 }
  wide()
  if G.a != 250 or G.b != 251 or G.c != 65000 or G.d != 4000000000 { return 8 }
  G.b += 1
  if G.a != 250 or G.b != 252 or G.c != 65000 { return 9 }
  42
}
