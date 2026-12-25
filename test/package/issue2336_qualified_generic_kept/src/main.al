via_z := fn(v : b::Box(u64)) -> u64 { return z::id(v) }
via_a := fn(v : b::Box(u64)) -> u64 { return a::id(v) }
via_b := fn(v : b::Box(u64)) -> u64 { return b::id(v) }
main := fn() -> u64 {
  v := b::mk(u64, 3)
  return via_z(v) + via_a(v) + via_b(v) + 1
}
## Compiled alone (the corpus walk), this file names modules it does not have.
## expect: reject
