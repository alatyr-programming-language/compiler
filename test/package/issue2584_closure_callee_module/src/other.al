ap := fn(f : fn(u64) -> u64, x : u64) -> u64 { t := f(x) ; t }
pub run := fn() -> u64 {
  k : u64 = 2
  g := fn(x : u64) -> u64 { x + k }
  ap(g, 10)
}
## Compiled alone (the corpus walk), this module file is a program with no entry declaration.
## expect: reject
