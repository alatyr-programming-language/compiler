## #2215 — `ptr(w[i])` checks its index as the load `w[i]` does (Types §6.4): an index at the length
## traps before any address is made.
## expect: trap
half := fn(p : ptr(u16)) -> u64 { u64(deref(p)) }

at := fn(i : usize) -> u64 {
  w : [u16; 4] = [100, 200, 300, 42]
  half(ptr(w[i]))
}

main := fn() -> u64 { at(4) }
