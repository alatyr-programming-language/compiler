## Issue #1747 / Types §4.4 — `u32` is 32 bits and `u64` 64: a narrowing is `u32(x)`, never a bitcast.
main := fn() -> u64 {
  x : u64 = 42
  y := unchecked bitcast(u32, x)
  u64(y)
}
## expect: reject "type mismatch at line 4"
