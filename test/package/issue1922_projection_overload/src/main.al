(P, twice) := helper
twice := fn(p : P) -> u64 { p.a * 2 }
half := fn(x : u64) -> u64 { x / 2 }
main := fn() -> u64 {
  p := P(a = 20)
  helper::twice(p.a) + half(4)
}
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject
