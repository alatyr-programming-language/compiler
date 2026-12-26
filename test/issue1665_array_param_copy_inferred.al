## e2e / #1665 — `ys := xs` of an array parameter copies every element into a local of its own (Functions
## §4.1, Types §6.4): a write to the copy does not reach the caller's array.
rd := fn(xs : [u64; 3]) -> u64 {
  ys := xs
  ys[0] + ys[1] * 10
}
own := fn(xs : [u64; 3]) -> u64 {
  mut ys := xs
  ys[0] = 40
  ys[0] + xs[0]
}
main := fn() -> u64 {
  a : [u64; 3] = [2, 4, 0]
  if own(a) != 42 { return 1 }
  if a[0] != 2 { return 2 }
  rd(a)
}
## expect: run 42
