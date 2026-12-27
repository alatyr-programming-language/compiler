ap := fn(f : fn(u64) -> u64, x : u64) -> u64 { f(x) + 1 }
main := fn() -> u64 {
  k : u64 = 2
  if other::run() != 12 { return 1 }
  g := fn(x : u64) -> u64 { x + k }
  ap(g, 39)
}
## Compiled alone (the corpus walk), this file names a module `other` it does not have.
## expect: reject
