## OP-13 (spec 1.15.0, Memory §1.6 "Store"; #2056): a store `place = rhs` evaluates the PLACE first —
## its base, its indices and its dereferences, left to right — then `rhs`, then stores. A built-in
## element store `a[i] = v` keeps OP-10: base, index, `v`, then the element check and the store.
##
## Each probe records its calls in `trace`, a digit per call: 1 the pointer, 2 the value, 3 the index.
##   `deref(pl(ptr(mut x))) = rv()`  pl, then rv  -> 12 (value first would give 21)   bit 1
##   `xs[ix()].f = rv()`             ix, then rv  -> 32                                bit 2
##   `ys[ix()] = rv()`               ix, then rv  -> 32 (OP-10, an array local)        bit 4
##   `G[ix()] = rv()`                ix, then rv  -> 32 (OP-10, a module-global array) bit 8
## and bit 16 when every probe stored 5 where it should. All right: 31.
## On the parent, `main` fell to the legacy emitter at `stmt DerefAssign` and answered 30 (the pointer
## probe ran `rv` first).
S := struct { f : u64, g : u64 }
mut trace : u64 = 0
mut G : [u64; 2] = [0, 0]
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
  trace = 0
  G[ix()] = rv()
  d := trace
  mut r : u64 = 0
  if a == 12 { r = r + 1 }
  if b == 32 { r = r + 2 }
  if c == 32 { r = r + 4 }
  if d == 32 { r = r + 8 }
  if x == 5 and xs[1].f == 5 and ys[1] == 5 and G[1] == 5 { r = r + 16 }
  r
}
## expect: run 31
