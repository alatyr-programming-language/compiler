## #1992: a scalar field read through a pointer to a struct the shared IR does not lay out whole (an
## array of `Option(ptr(u8))` follows, as in `LCtx`), when every child before the field is one IR-39's
## image rule proves: a niche-folded `Option(ptr(u8))`, an enum of scalar components and a word-image
## struct. `rd`, `re` and `rw` are IR-built on x86_64: the word prefix steps over those children.
## `rz` reads past the unproven array and stays legacy. `mk` holds a float local, which keeps it on the
## legacy emitter, so legacy code writes the struct the IR-built readers read. Each child holds non-zero
## words, so a reader one word off answers a wrong sum.
Pt := struct { x : u64, y : u64 }
Sh := enum { Dot(u64), Box(u64, u64) }
P := struct { a : u64, nx : Option(ptr(u8)), b : u64, sh : Sh, c : u64, pt : Pt, d : u64, os : [Option(ptr(u8)); 2], z : u64 }
rd := fn(p : ptr(P)) -> u64 { p.a + p.b }
re := fn(p : ptr(P)) -> u64 { deref(p).c * 2 }
rw := fn(p : ptr(P)) -> u64 { p.d }
rz := fn(p : ptr(P)) -> u64 { p.z }
mk := fn(c : u64) -> P {
  z : f64 = 1.0
  n := Option(ptr(u8)).None
  P(a = 1, nx = n, b = 2, sh = Sh.Box(5, 6), c = c, pt = Pt(x = 3, y = 4), d = 30, os = [n, n], z = 9)
}
main := fn() -> u64 {
  s := mk(4)
  if rd(ptr(s)) != 3 { return 1 }
  if re(ptr(s)) != 8 { return 2 }
  if rw(ptr(s)) != 30 { return 3 }
  if rz(ptr(s)) != 9 { return 4 }
  ## 3 + 8 + 30 + 1 = 42
  rd(ptr(s)) + re(ptr(s)) + rw(ptr(s)) + 1
}
## expect: run 42
