## #1992: the x86_64 IR selector addresses a module array global whose cells the legacy data emitter lays
## down one word per element (`lower_layout::global_word_array_cells`: a literal or `[v; N]`
## initializer of word scalars), as the aarch64 and riscv64 selectors do. `put`, `get`, `bump`, `tab`
## and `main` are IR-built; `lput` and `lsum` hold a float local, which keeps them on the legacy
## emitter. So the same cells are written and read from both sides: an IR-built writer and a legacy
## reader, a legacy writer and an IR-built reader, a mutable `[0; N]` run and an immutable literal run
## with a negative element.
mut GA : [u64; 6] = [0; 6]
GT : [i64; 4] = [5, 0 - 6, 7, 8]
put := fn(i : usize, v : u64) { GA[i] = v }
get := fn(i : usize) -> u64 { GA[i] }
bump := fn(i : usize) { GA[i] = GA[i] + 1 }
tab := fn(i : usize) -> i64 { GT[i] }
lput := fn(i : usize, v : u64) {
  z : f64 = 1.0
  GA[i] = v
}
lsum := fn() -> u64 {
  z : f64 = 2.0
  mut s : u64 = 0
  mut i : usize = 0
  while i < 6 {
    s = s + GA[i] * u64(i + 1)
    i = i + 1
  }
  s
}
main := fn() -> u64 {
  put(0, 3)
  put(5, 2)
  bump(5)
  ## 3 * 1 + 3 * 6 = 21
  if lsum() != 21 { return 1 }
  lput(2, 9)
  if get(2) != 9 or get(0) != 3 or get(5) != 3 or get(1) != 0 { return 2 }
  if tab(0) != 5 or tab(1) != 0 - 6 or tab(3) != 8 { return 3 }
  if tab(1) + tab(2) != 1 { return 4 }
  42
}
## expect: run 42
## The `ir_cross` row in scripts/e2e.sh keeps the legacy side legacy once the shared IR builds a float local.
