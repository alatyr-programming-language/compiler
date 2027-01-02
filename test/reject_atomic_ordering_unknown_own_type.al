## sema — an `Ordering` the program declares adds no name to the orderings of the built-in `atomic::load`.
Ordering := enum { full, half }
mut X : u64 = 0
main := fn() -> u64 {
  p := ptr(X)
  atomic::load(p, Ordering.full)
}
## expect: reject
