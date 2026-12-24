## expect: reject "type mismatch" "at line 8"
## #1700, Functions §2.3: the same rule for an `out` parameter.

put := fn(out x : u64) { x = 40 }
main := fn() -> u8 {
  mut a : u32 = 2
  mut b : u32 = 2
  put(a)
  u8(a + b)
}
