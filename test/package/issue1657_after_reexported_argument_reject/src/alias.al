pub T := a::T
pub tail := fn() -> u64 {
  o : a::Box(T) = a::mk()
  o.w
}
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject
