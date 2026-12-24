## expect: reject "type mismatch" "at line 7"
## #1700, Functions §2.3: `i64` and `u64` are two types of one width; neither is the other's place.

put := fn(in out x : u64) { x = x + 1 }
main := fn() -> u8 {
  mut a : i64 = 41
  put(a)
  u8(a)
}
