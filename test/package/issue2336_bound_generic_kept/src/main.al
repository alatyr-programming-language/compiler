id := z::id
m := z
bare := fn(v : b::Box(u64)) -> u64 { return id(v) }
method := fn(v : b::Box(u64)) -> u64 { return v.id() }
aliased := fn(v : b::Box(u64)) -> u64 { return m::id(v) }
exported := fn(v : b::Box(u64)) -> u64 { return y::id(v) }
main := fn() -> u64 {
  v := b::mk(u64, 3)
  return bare(v) + method(v) + aliased(v) + exported(v) + geo::child::both() + hub::leaf::both()
}
## Compiled alone (the corpus walk), this file names modules it does not have.
## expect: reject
