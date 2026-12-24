## The element type of a range is the WIDER of its two typed bounds, whichever bound it is (Control Flow
## §6, CF-13): `lo : u8 .. hi : u32` yields `u32`, so `i + 1` at 255 is 256 and does not overflow.
## Parent `89cf5a14` (x86_64, omen): the variable took the lower bound's `u8`, and `i + 1` trapped.
sum := fn(lo : u8, hi : u32) -> u64 {
  mut s : u64 = 0
  for i in lo..hi { s = s + u64(i + 1) }
  s
}
main := fn() -> u64 {
  if sum(250, 260) != 2555 { return 1 }
  42
}
## expect: run 42
