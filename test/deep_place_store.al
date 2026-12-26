## A store through any place of Grammar §3.3 reaches it (#1992): `h.hs[i].v[j] = v`, an index, a field and an
## index below a field, matched no form the statement parser named one by one. The line was read as a value, so
## the store was dropped, its right-hand side became the block's value, and every later statement was lost
## without a diagnostic. Each place below stands before statements that read it and its neighbours.
Arr := struct { k : i64, v : [i64; 4] }
Hold := struct { hs : [Arr; 2], n : i64 }

through := fn(p : ptr(mut Hold), i : usize) {
  deref(p).hs[i].v[0] = 11
  p.hs[i].v[2] = 13
}

main := fn() -> i64 {
  mut h := Hold(hs = [Arr(k = 1, v = [1, 2, 3, 4]), Arr(k = 2, v = [5, 6, 7, 8])], n = 3)
  i : usize = 1
  h.hs[i].v[i] = 70
  if h.hs[1].v[1] != 70 or h.hs[0].v[1] != 2 or h.hs[1].v[0] != 5 { return 1 }
  h.hs[0].v[i] += 30
  h.hs[0].v[3] = h.hs[0].v[i] + 1
  if h.hs[0].v[1] != 32 or h.hs[0].v[3] != 33 or h.hs[1].v[3] != 8 { return 2 }
  through(ptr(mut h), 0)
  if h.hs[0].v[0] != 11 or h.hs[0].v[2] != 13 or h.hs[0].v[1] != 32 { return 3 }
  if h.hs[0].k != 1 or h.hs[1].k != 2 or h.n != 3 { return 4 }
  42
}
## expect: run 42
