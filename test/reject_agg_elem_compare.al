## Stdlib appendix §2.6: `==` of two whole elements of a fixed-array parameter (`ps[0] == ps[1]` over `[P; 2]`)
## whose struct holds a `str`. The strings compare by content, so `"a"` and `"b"` differ. The legacy x86_64 emitter
## refuses it; the shared IR compares the elements field by field (#1992). aarch64, riscv64 and wasm still trap.
## expect(x86_64): run 42
P := struct { x : u64, s : str }
cmp := fn(ps : [P; 2]) -> u64 {
  if ps[0] == ps[1] { return 1 }
  return 42
}
main := fn() -> u64 {
  ps : [P; 2] = [P(x = 1, s = "a"), P(x = 1, s = "b")]
  cmp(ps)
}
