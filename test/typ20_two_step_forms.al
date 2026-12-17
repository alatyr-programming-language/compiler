## e2e / issue #2057 — Types §4.4 (TYP-20): the two-step crossing through `usize` stays well-formed, as do
## equal-width bitcasts between integers and floating-point types that involve no pointer.
##
## Measured on omen (all four backends): x86_64, aarch64 and riscv64 run to 42 and must keep running.
## wasm traps (run/134): `p := ptr(x)` takes the address of a stack local, which the wasm emitter cannot
## resolve to a linear-memory place — the `ptr(place)` fail-loud stub of #1188, registered in
## known-deviations.tsv. The crossing itself is well-formed; this is a wasm lowering limit, not a TYP-20 question.
main := fn() -> u64 {
  x : u64 = 30
  p := ptr(x)
  f := bitcast(f64, unchecked bitcast(usize, p))
  q := unchecked bitcast(ptr(u64), bitcast(usize, f))
  w : u32 = 12
  g := bitcast(f32, w)
  back : u32 = bitcast(u32, g)
  deref(q) + u64(back)
}
## expect: run 42
