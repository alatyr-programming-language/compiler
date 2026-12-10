## #1841 / Memory §4.3: `q : ptr(u8)` loaded from `deref(p)` reads ONE byte, 258 & 0xFF = 2, so the
## program answers 42 (7 = the whole word, 9 = anything else). aarch64 and riscv64 once read the word.
rd4 := fn(h : usize) -> u64 { p : ptr(ptr(u8)) = unchecked bitcast(ptr(ptr(u8)), h); q : ptr(u8) = deref(p); u64(deref(q)) }
main := fn() -> u64 {
  mut x : u64 = 258
  mut px : ptr(u64) = ptr(x)
  h := unchecked bitcast(usize, ptr(px))
  v := rd4(h)
  if v == 2 { return 42 }
  if v == 258 { return 7 }
  9
}
## expect: run 42
