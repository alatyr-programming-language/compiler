## expect: reject "type mismatch" "at line 8"
## #1700, Functions §2.3: a field place has its declared type, here `u32` for an `in out` `u64`.

S := struct { mut a : u32, mut b : u32 }
put := fn(in out x : u64) { x = 4294967336 }
main := fn() -> u8 {
  mut s := S(a = 2, b = 5)
  put(s.a)
  u8(s.a + s.b)
}
