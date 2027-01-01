## sema — `Ordering` has five variants (Concurrency §2): a name that is none of them is no ordering.
mut X : u64 = 0
main := fn() -> u64 {
  p := ptr(X)
  fence(Ordering.full)
  atomic::load(p, Ordering.seq_cst)
}
## expect: reject
