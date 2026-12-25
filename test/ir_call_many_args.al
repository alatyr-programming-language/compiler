## A call of more than sixteen arguments (Functions §4): each lands in its own parameter, the narrow and the
## negative ones at their own values, and an `in out` one past the registers writes the caller's place.
P := struct { a : i64, b : i64 }
mix := fn(a0 : i64, a1 : i64, a2 : u8, a3 : i64, a4 : bool, a5 : i64, a6 : i32, a7 : i64, a8 : i64, a9 : i64,
  b0 : i64, b1 : i64, b2 : i64, b3 : u64, b4 : i64, b5 : i64, b6 : i64, b7 : i64, in out o : P, b9 : i64) -> i64 {
  mut r : i64 = a0 - a1 * 2 + i64(a2) * 3 - a3 * 5 + i64(a6) * 7
  if a4 { r = r + 11 }
  r = r + a5 * 13 - a7 * 17 + a8 * 19 - a9 * 23 + b0 * 29 - b1 * 31 + b2 * 37 - i64(b3) * 41 + b4 * 43
  r = r - b5 * 47 + b6 * 53 - b7 * 59 + b9 * 61
  o.b = o.b + b9
  r
}
## seventeen and eighteen, an odd and an even count on the stack, called with a call pending
last17 := fn(a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, h : u64, i : u64, j : u64, k : u64, l : u64, m : u64, n : u64, o : u64, p : u64, q : u64) -> u64 { p * 100 + q - a }
last18 := fn(a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, h : u64, i : u64, j : u64, k : u64, l : u64, m : u64, n : u64, o : u64, p : u64, q : u64, r : u64) -> u64 { q * 100 + r - g }
both := fn(x : u64) -> u64 {
  mut z := x
  defer { z = 0 }
  last17(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, last18(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, z, 18)) + z
}
run := fn(in out o : P, n : i64) -> i64 {
  mix(1, 2, 250, 0 - 4, true, 6, 0 - 7, 8, 9, 10, 0 - 11, 12, 13, 14, 15, 16, 0 - 17, 18, o, n)
}
main := fn() -> i64 {
  mut o := P(a = 3, b = 4)
  want : i64 = 1 - 4 + 750 + 20 - 49 + 11 + 78 - 136 + 171 - 230 - 319 - 372 + 481 - 574 + 645 - 752 - 901 - 1062 - 1220
  if run(o, 0 - 20) != want { return 1 }
  if o.a != 3 or o.b != 0 - 16 { return 2 }
  if both(17) != 1600 + 1711 - 1 + 17 { return 3 }
  42
}
## expect: run 42
