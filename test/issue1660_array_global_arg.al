## e2e / #1660 — a module global array as an array argument: an `in` parameter gets a copy (Functions §4.1), so
## a callee that writes the global keeps its value; an `in out` one gets the global itself (§2.1).
G : [u64; 3] = [10, 20, 12]
U := [10, 20, 12]
mut M : [u64; 3] = [10, 20, 12]
rd := fn(xs : [u64; 3]) -> u64 { xs[0] + xs[1] + xs[2] }
wr := fn() { M[0] = 5 }
own := fn(xs : [u64; 3]) -> u64 { wr(); xs[0] + xs[1] + xs[2] }
put := fn(in out xs : [u64; 3]) { xs[2] = 30 }
sh := fn(G : [u64; 3]) -> u64 { rd(G) }
main := fn() -> u8 {
  if rd(G) != 42 { return 1 }
  if rd(U) != 42 { return 2 }
  if own(M) != 42 { return 3 }
  if M[0] != 5 { return 4 }
  put(M)
  if M[2] != 30 { return 5 }
  c : [u64; 3] = G
  if c[1] != 20 { return 6 }
  if sh([1, 2, 3]) != 6 { return 7 }
  42
}
## expect: run 42
