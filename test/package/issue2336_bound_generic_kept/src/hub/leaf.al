bare := fn(v : b::Box(u64)) -> u64 { return id(v) + m::id(v) }
method := fn(v : b::Box(u64)) -> u64 { return v.id() + m::id(v) }
pub both := fn() -> u64 {
  v := b::mk(u64, 3)
  return bare(v) + method(v)
}
## A library module of the package: compiled alone it has no `main`.
## expect: reject
