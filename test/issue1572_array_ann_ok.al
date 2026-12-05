## Issue #1572 — the same array type spelled another way still binds: the fence refuses only a CERTAIN
## difference (literal lengths by value, primitive element names), and leaves a named length, an alias
## and a function type alone, at the top level and nested (review of #2004).
## Accept-only: the value of a respelled-length copy is #1834's (it miscopies on x86_64).
K := 3
J := 2
U := u64
one := fn(x : u64) -> u64 { x }
main := fn() -> u64 {
  xs : [u64; 3] = [40, 1, 1]
  ys : [u64; 0_3] = xs
  zs : [u64; K] = ys
  ns : [[u64; 2]; 2] = [[1, 2], [3, 4]]
  ms : [[u64; J]; 2] = ns
  os : [[u64; 0_2]; 2] = ns
  fs : [fn(u64) -> u64; 1] = [one]
  gs : [fn(U) -> u64; 1] = fs
  hs : [fn(u64)->u64; 1] = fs
  zs[0] + ms[0][0] + os[0][0] + gs[0](0) + hs[0](0)
}
## expect: accept
