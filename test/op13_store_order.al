## OP-13 (spec 1.15.0, Memory §1.6 "Store"; #2056): a store `place = rhs` evaluates the PLACE first —
## its base, its indices and its dereferences, left to right — then `rhs`, then stores. A built-in
## element store `a[i] = v` keeps OP-10: base, index, `v`, then the element check and the store.
##
## Each probe records its calls in `trace`, a digit per call: 1 the pointer, 2 the value, 3 the index.
##   `deref(pl(ptr(mut x))) = rv()`  pl, then rv  -> 12 (value first would give 21)  bit 1
##   `xs[ix()].f = rv()`             ix, then rv  -> 32                               bit 2
##   `ys[ix()] = rv()`               ix, then rv  -> 32 (OP-10)                       bit 4
## and bit 8 when every probe stored 5 where it should. All right: 15.
## On the parent (4e7bc3e1) `main` fell to the legacy emitter at `stmt DerefAssign` and answered 8:
## every probe stored its value, each ran `rv` first (21, 23, 23).
S := struct { f : u64, g : u64 }
mut trace : u64 = 0
pl := fn(p : ptr(mut u64)) -> ptr(mut u64) {
  trace = trace * 10 + 1
  p
}
rv := fn() -> u64 {
  trace = trace * 10 + 2
  5
}
ix := fn() -> u64 {
  trace = trace * 10 + 3
  1
}
main := fn() -> u64 {
  mut x : u64 = 0
  deref(pl(ptr(mut x))) = rv()
  a := trace
  trace = 0
  mut xs : [S; 2] = [S(f = 0, g = 0), S(f = 0, g = 0)]
  xs[ix()].f = rv()
  b := trace
  trace = 0
  mut ys : [u64; 2] = [0, 0]
  ys[ix()] = rv()
  c := trace
  mut r : u64 = 0
  if a == 12 { r = r + 1 }
  if b == 32 { r = r + 2 }
  if c == 32 { r = r + 4 }
  if x == 5 and xs[1].f == 5 and ys[1] == 5 { r = r + 8 }
  r
}
## expect: run 15
