## e2e / #1696 — every place a scalar `in out` argument may name is written in place (Functions §2.1,
## §2.3), in functions that also take a module global's address: a field of a local, of an `in out`
## parameter and through a pointer, and an element of an `in out` array parameter.
mut G : u64 = 0
S := struct { mut a : u64, mut b : u64 }
put := fn(in out x : u64) { x = x + 40 }
by_param := fn(in out p : S) { g := ptr(G); put(p.b) }
by_ptr := fn(p : ptr(mut S)) { g := ptr(G); put(deref(p).b) }
by_elem := fn(in out xs : [u64; 3]) { g := ptr(G); put(xs[1]) }
main := fn() -> u64 {
  g := ptr(G)
  mut s := S(a = 1, b = 2)
  put(s.b)
  if s.b != 42 or s.a != 1 { return 1 }
  mut t := S(a = 1, b = 2)
  by_param(t)
  if t.b != 42 or t.a != 1 { return 2 }
  mut u := S(a = 1, b = 2)
  by_ptr(ptr(mut u))
  if u.b != 42 or u.a != 1 { return 3 }
  mut xs : [u64; 3] = [1, 2, 3]
  by_elem(xs)
  if xs[1] != 42 or xs[0] + xs[2] != 4 { return 4 }
  s.b
}
## expect: run 42
