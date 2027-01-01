## sema — `Ordering` has five variants (Concurrency §2): a name that is none of them is no ordering.
mut X : u64 = 0
main := fn() -> u64 {
  p := ptr(X)
  atomic::fetch_add(p, 1, Ordering.bogus)
}
## expect: reject
