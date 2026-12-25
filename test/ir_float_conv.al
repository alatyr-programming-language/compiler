## #1992: the conversions between integers and floats, and `bitcast` between them, are built by the
## shared IR (Types §4.2, §4.4; Concurrency §7.7). Every check returns its own code; 42 when all hold.
## The trapping side is `trap_f2i_*.al`.
##
##   * `ints` — an integer rounds once, ties to even;
##   * `floats` — a float goes toward zero, at the edges of every range the type still holds;
##   * `bits` — `bitcast` keeps the bits, the sign of a zero and a NaN's payload included.
## The conversions every legacy emitter answers wrongly (#2440) are in `ir_float_wrong_test`, scripts/e2e.sh.
ints := fn(neg : i64) -> u64 {
  if f64(neg) != -9007199254740992.0 { return 4 }
  if f64(neg - 2) != -9007199254740996.0 { return 5 }
  s : i8 = -128
  if f64(s) != -128.0 or f32(s) != -128.0 { return 8 }
  w : u32 = 4294967295
  if f64(w) != 4294967295.0 { return 9 }
  if f64(3) / 2.0 != 1.5 or f32(3) / 2.0 != 1.5 { return 10 }
  0
}
floats := fn() -> u64 {
  a := 3.9
  if i64(a) != 3 or i64(-a) != -3 or u8(a) != 3 { return 11 }
  if i64(-9223372036854775808.0) != -9223372036854775807 - 1 { return 12 }
  if u64(18446744073709549568.0) != 18446744073709549568 { return 13 }
  if u64(9223372036854775808.0) != 9223372036854775808 { return 14 }
  if i8(-128.9) != -128 or i8(127.9) != 127 { return 15 }
  if u8(-0.9) != 0 or u64(-0.9) != 0 or u8(255.9) != 255 { return 16 }
  if i32(-2147483648.9) != -2147483648 or u32(4294967295.9) != 4294967295 { return 17 }
  b : f32 = 16777216.0
  if u32(b) != 16777216 or i16(-b / 1024.0) != -16384 { return 18 }
  if f64(b) != 16777216.0 { return 19 }
  0
}
bits := fn(x : u64) -> u64 {
  if bitcast(f64, x) != 1.0 { return 21 }
  if bitcast(u64, -2.0) != 13835058055282163712 { return 22 }
  if bitcast(i64, -2.0) >= 0 { return 23 }
  z := 0.0
  if bitcast(u64, -z) != 9223372036854775808 { return 27 }
  n := bitcast(f64, x + 4611686018427387905)
  if bitcast(u64, n) != x + 4611686018427387905 { return 28 }
  0
}
main := fn() -> u64 {
  mut r := ints(-9007199254740993)
  if r != 0 { return r }
  r = floats()
  if r != 0 { return r }
  r = bits(4607182418800017408)
  if r != 0 { return r }
  42
}
## expect: run 42
