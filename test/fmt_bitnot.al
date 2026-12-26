## expect: run 42
## `~x` is stored as `x ^ <all ones>`; fmt prints the operator its author wrote (#2142), and leaves an
## xor with a written mask alone.
flip8 := fn(x : u8) -> u8 { ~x }
flip := fn(n : i64) -> i64 {
  y   :=   ~(0 - n)
  y
}
main := fn() -> u64 {
  a : u64 = 0xF0
  if flip8(213) != 42 { return 1 }
  if flip(43) != 42 { return 2 }
  if ~a & 0xFF != 0x0F { return 3 }
  if (a ^ ~a) != ~u64(0) { return 4 }
  if a ^ 18446744073709551615 != ~a { return 5 }
  if ~~a != a { return 6 }
  42
}
