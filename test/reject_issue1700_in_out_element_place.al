## expect: reject "type mismatch" "at line 7"
## #1700, Functions §2.3: an array element has the element type, here `u32` for an `in out` `u64`.

put := fn(in out x : u64) { x = 4294967336 }
main := fn() -> u8 {
  mut xs : [u32; 2] = [2, 5]
  put(xs[0])
  u8(xs[0] + xs[1])
}
