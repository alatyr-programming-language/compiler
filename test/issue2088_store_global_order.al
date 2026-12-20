## #2088 / OP-10: a module-global element store evaluates the index before the value.
mut trace : u64 = 0
mut G : [u64; 2] = [0, 0]
rv := fn() -> u64 { trace = trace * 10 + 2; 5 }
ix := fn() -> u64 { trace = trace * 10 + 3; 1 }
main := fn() -> u64 {
  G[ix()] = rv()
  trace
}
## expect: run 32
