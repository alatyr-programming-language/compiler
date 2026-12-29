## sema — `Ordering` has five variants (Concurrency §2): a name that is none of them is no ordering.
mut X : u64 = 0
main := fn() -> u64 {
  p := ptr(X)
  r := atomic::cas_strong(p, 0, 1, Ordering.seq_cst, Ordering.none)
  r.0
}
## expect: reject
