## #1907 / Control Flow §4 (`for` over an array): the three `Some` payloads of a `[E; 3]` parameter sum
## to 10 + 20 + 12 = 42. x86_64 once crashed (SIGSEGV) on it.
E := enum { None, Some(u64) }
sum_opts := fn(xs : [E; 3]) -> u64 {
  mut n : u64 = 0
  for o in xs {
    match o {
      E::Some(v) => { n = n + v }
      E::None => {}
    }
  }
  return n
}
main := fn() -> u64 {
  t : [E; 3] = [E.Some(10), E.Some(20), E.Some(12)]
  sum_opts(t)
}
## expect(x86_64): run 42
