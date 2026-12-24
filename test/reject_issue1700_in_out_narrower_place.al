## expect: reject "type mismatch" "at line 9"
## #1700, Functions §2.3: an `in out` argument is a place of the matching type. A `u32` place does not
## match a `u64` parameter, and widening yields a value, not a place.

put := fn(in out x : u64) { x = 4294967336 }
main := fn() -> u8 {
  mut a : u32 = 2
  mut b : u32 = 5
  put(a)
  u8(a + b)
}
