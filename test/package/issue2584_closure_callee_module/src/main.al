ap := fn(f : fn(u64) -> u64, x : u64) -> u64 { f(x) + 1 }
same := fn(x : u64) -> u64 { x }
## named, after a call: the closure cannot change, so the order cannot be seen
named := fn() -> u64 {
  k : u64 = 2
  g := fn(x : u64) -> u64 { x + k }
  ap(x = same(10), f = g)
}
main := fn() -> u64 {
  k : u64 = 2
  if other::run() != 12 { return 1 }
  if named() != 13 { return 2 }
  g := fn(x : u64) -> u64 { x + k }
  ap(g, 39)
}
## Compiled alone (the corpus walk), this file names a module `other` it does not have.
## expect: reject
