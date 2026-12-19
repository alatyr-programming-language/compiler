## Seed-forms row `deref_call_struct_arg` (#1345, state `tree`): a wide struct read whole through
## `deref(<call>)` and passed straight on as a by-value argument, `take(deref(get(ptr(mut t), k)), 39, 4)`.
## The legacy x86_64 emitter does not pass the pointee as the struct argument, so the callee reads
## through a bad address and dies with SIGSEGV (seed and tree alike; a five-word struct outside a loop
## answers correctly). Due 42. Workaround: src/lower.al:mark_qualified_name binds the `Decl` to a local
## (`kd`) before passing it to `overload_member`.
D := struct { ns : usize, nl : usize, v : u64, isf : bool, k : u8, ar : usize, f1 : u64, f2 : u64, f3 : u64, f4 : u64, f5 : u64, f6 : u64, f7 : u64, f8 : u64, ms : usize, ml : usize }
get := fn(p : ptr(mut D), i : usize) -> ptr(D) { p }
take := fn(d : D, x : usize, y : usize) -> bool { d.ms == x and d.k == 1 }
main := fn() -> u64 {
  mut t := D(ns = 1, nl = 2, v = 3, isf = true, k = 1, ar = 0, f1 = 0, f2 = 0, f3 = 0, f4 = 0, f5 = 0, f6 = 0, f7 = 0, f8 = 0, ms = 39, ml = 4)
  mut k : usize = 0
  mut r : u64 = 1
  while k < 1 {
    if take(deref(get(ptr(mut t), k)), 39, 4) { r = 42 }
    k += 1
  }
  r
}
