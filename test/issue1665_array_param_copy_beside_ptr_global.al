## e2e / #1665 — `ys : [u64; 3] = xs` of an array parameter copies its elements (Functions §4.1), called
## from a function that takes a module global's address.
mut G : u64 = 0
rd := fn(xs : [u64; 3]) -> u64 {
  ys : [u64; 3] = xs
  ys[0] + ys[1] * 10
}
main := fn() -> u8 {
  g := ptr(G)
  a : [u64; 3] = [2, 4, 0]
  if rd(a) != 42 { return 1 }
  42
}
## expect: run 42
