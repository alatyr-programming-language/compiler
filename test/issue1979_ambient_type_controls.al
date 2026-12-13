## e2e / issue #1979 — the controls: an ambient whose type IS the concrete allocator parameter's.
##
## Functions §5.5 (MEM-15): with `ptr(mut Arena)` declared, an `Arena` ambient fills the elided
## argument — whether its type is inferred (`m.region()`), annotated bare, or annotated by its path —
## and an explicit argument is passed as written. None of these may be refused by the type check of
## the elided argument; a nested scope's inner ambient is the one checked.
##
## Each check owns a code from 100 up; 42 means all held.
f := fn(a : ptr(mut Arena), x : u64) -> u64 { x }
main := fn() -> u64 {
  match std::os::arena(65536) {
    Result::Ok(m) => {
      mut ar := m.region()
      mut br : Arena = m.region()
      mut cr : alloc::Arena = m.region()
      mut n : u64 = 0
      alloc::with(ar) { n = n + f(10) }
      alloc::with(br) { n = n + f(10) }
      alloc::with(cr) { n = n + f(10) }
      alloc::with(m) { alloc::with(ar) { n = n + f(10) } }
      n = n + f(ptr(mut ar), 2)
      fm := std::os::free(m)
      if n != 42 { return 100 }
      return n
    }
    Result::Err(e) => { return 101 }
  }
}
## expect: run 42
