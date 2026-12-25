## #1992: a scalar field read through a pointer to a struct the shared IR does not lay out whole (an
## array of `u32` follows), when every child before the field is one the word-prefix rule proves: a
## niche-folded `Option(ptr(u64))`, an enum of scalar components, a word-image struct, an array of
## niche-folded `Option(ptr(u64))` and a brand over `u64` — the shapes `LCtx` has. `rd`, `re`, `rw`, `rt`
## and `rv` are IR-built on x86_64, and so is `set`, which stores to prefix fields; the field `z` past
## the `u32` array stays out of the prefix. `main` holds a float local, which keeps it on the legacy
## emitter, so legacy code writes the words the IR-built readers read and reads the words `set` writes.
## Each child holds non-zero words, so a reader or writer one word off answers a wrong sum.
Pt := struct { x : u64, y : u64 }
Sh := enum { Dot(u64), Box(u64, u64) }
Tag := brand(u64)
P := struct {
  a : u64, nx : Option(ptr(u64)), b : u64, sh : Sh, c : u64, pt : Pt, d : u64, os : [Option(ptr(u64)); 3],
  t : Tag, v : u64, hs : [u32; 2], z : u64
}
rd := fn(p : ptr(P)) -> u64 { p.a + p.b }
re := fn(p : ptr(P)) -> u64 { deref(p).c * 2 }
rw := fn(p : ptr(P)) -> u64 { p.d }
rt := fn(p : ptr(P)) -> Tag { p.t }
rv := fn(p : ptr(P)) -> u64 { p.v }
## IR: the store half, `p.f = v` in the word prefix.
set := fn(p : ptr(mut P), d : u64, t : Tag) {
  p.d = d
  p.t = t
  p.v = p.v + 1
}
main := fn() -> u64 {
  z : f64 = 1.0
  k : u64 = 7
  n := Option(ptr(u64)).None
  o := Option(ptr(u64)).Some(ptr(k))
  mut s := P(a = 1, nx = o, b = 2, sh = Sh.Box(5, 6), c = 4, pt = Pt(x = 3, y = 4), d = 30, os = [o, n, o],
    t = Tag(11), v = 12, hs = [u32(13), u32(14)], z = 9)
  if rd(ptr(s)) != 3 { return 1 }
  if re(ptr(s)) != 8 { return 2 }
  if rw(ptr(s)) != 30 { return 3 }
  if u64(rt(ptr(s))) != 11 { return 4 }
  if rv(ptr(s)) != 12 { return 5 }
  set(ptr(mut s), 20, Tag(3))
  ## 20 + 3 + 13 + 9 + 4 = 49, read back by legacy code
  if s.d + u64(s.t) + s.v + s.z + s.c != 49 { return 6 }
  if rw(ptr(s)) != 20 or u64(rt(ptr(s))) != 3 or rd(ptr(s)) != 3 { return 7 }
  s.d = 30
  ## 3 + 8 + 30 + 1 = 42
  rd(ptr(s)) + re(ptr(s)) + rw(ptr(s)) + 1
}
## expect: run 42
## The `ir_cross` row in scripts/e2e.sh keeps the legacy side legacy once the shared IR builds a float local.
