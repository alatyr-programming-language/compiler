(P, twice, ## not half (nor any other name of helper)
 thrice) := helper
twice := fn(p : P) -> u64 { p.a * 2 }
thrice := fn(p : P) -> u64 { p.a * 3 }
half := fn(x : u64) -> u64 { x / 2 }
main := fn() -> u64 {
  p := P(a = 14)
  inner::thrice(p.a) - helper::twice(1) + half(4)
}
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject
