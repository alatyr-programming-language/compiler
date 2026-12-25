main := fn() -> u64 {
  n := a::h(1)
  b::f(b::E.Some(n))
}
## compiled alone, `a` and `b` name no module
## expect: reject
