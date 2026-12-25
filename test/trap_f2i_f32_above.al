## #1992 / Concurrency §7.7: an `f32` source is guarded at its own value. 4294967296.0 is the `f32`
## nearest to `u32`'s largest value and one past it, so `u32(x)` traps; the `f32` just below converts.
main := fn() -> u64 {
  below : f32 = 4294967040.0
  if u32(below) != 4294967040 { return 1 }
  above : f32 = 4294967295.0
  v := u32(above)
  if v == 0 { return 2 }
  3
}
## expect: trap
