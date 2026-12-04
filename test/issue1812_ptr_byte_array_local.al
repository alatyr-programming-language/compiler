## e2e / #1812 — `ptr(bs)` of a local `[u8; N]` is the address of its element 0.
##
## Memory §4.3: `ptr` and `deref` are inverse on a memory-resident place; Types §6.4: element 0 of an
## array sits at the array's address. x86_64's legacy emitter took the word-array formula for the byte
## array's address, one word below its bytes, and answered 0 with a clean compile. The shared IR now
## builds `ptr(bs)` (#1995), so `main` is selected from it (`check_ir_took`).
main := fn() -> u64 {
  mut bs : [u8; 3] = [42, 9, 3]
  h := unchecked bitcast(usize, ptr(bs))
  q : ptr(u8) = unchecked bitcast(ptr(u8), h)
  u64(deref(q))
}
## expect: run 42
