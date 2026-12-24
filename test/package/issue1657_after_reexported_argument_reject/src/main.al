(T) := a
main := fn() -> u64 {
  o : a::Box(T) = a::mk()
  e : u64 = "x"
  o.v + e + alias::tail()
}
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject
