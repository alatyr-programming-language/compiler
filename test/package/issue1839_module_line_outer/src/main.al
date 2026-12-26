main := fn() -> u64 {
  if m::leaf() != 11 { return 1 }
  if m::event() != 12 { return 2 }
  if s::own() != 19 { return 3 }
  42 + n::zero()
}
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject
