## #1992: a call of an `@abi(c)` function (Functions §6.1, FN-9) is emitted from the shared IR on x86_64:
## the arguments go to the System V places the callee reads, and the result is taken from where it leaves
## it. `foreign` keeps its callee on `emit_fn` (a float local), so one side of each shape below is checked
## against the other emitter; the C stubs of `test/ffi` check the definitions.
##   * `words`: six registers and two words of the stack area, then an odd count with its pad word;
##   * `narrow`: arguments and a result below a word;
##   * `pair`: a two-word struct in registers, and one on the stack whole when a single register is left;
##   * `wide`: a three-word struct copied to the stack area, which the callee may write, not the caller's;
##   * `result`: a struct of one, two and three words, the last through the hidden pointer;
##   * `nested`: a call as an argument of another, evaluated left to right (Expressions §5).
## spec: Functions §2.2, §6.1; ABI appendix §2, §4.1
P1 := struct { x : i64 }
P2 := struct { x : i64, y : i64 }
P3 := struct { mut x : i64, y : i64, z : i64 }
mut seen : i64 = 0

@export("icc_eight") eight := @abi(c) fn(a : i64, b : i64, c : i64, d : i64, e : i64, f : i64, g : i64, h : i64) -> i64 {
  a + b * 2 + c * 3 + d * 4 + e * 5 + f * 6 + g * 7 - h * 8
}
@export("icc_seven") seven := @abi(c) fn(a : i64, b : i64, c : i64, d : i64, e : i64, f : i64, g : i64) -> i64 { g * 10 - a - f }
@export("icc_low") low := @abi(c) fn(a : i8, b : u16, c : bool) -> i8 { if c { a - i8(b) } else { a } }
@export("icc_even") even := @abi(c) fn(a : i64) -> bool { a % 2 == 0 }
@export("icc_sum") sum := @abi(c) fn(a : i64, p : P2, b : i64) -> i64 { a + p.x * 10 - p.y + b * 100 }
@export("icc_mix") mix := @abi(c) fn(a : i64, b : i64, c : i64, d : i64, e : i64, p : P2, f : i64) -> i64 {
  a + b + c + d + e + p.x * 10 - p.y + f * 100
}
@export("icc_far") far := @abi(c) fn(a : i64, p : P3, b : i64) -> i64 { a + p.x * 10 + p.y * 100 - p.z + b }
@export("icc_one") one := @abi(c) fn(k : i64) -> P1 { P1(x = k + 1) }
@export("icc_two") two := @abi(c) fn(k : i64, m : i64) -> P2 { P2(x = k - m, y = m) }
@export("icc_three") three := @abi(c) fn(k : i64, p : P2) -> P3 { P3(x = k, y = p.x, z = p.y) }
@export("icc_note") note := @abi(c) fn(k : i64) -> i64 { seen = seen * 10 + k ; k }
@export("icc_legacy") legacy := @abi(c) fn(a : i64, p : P2, q : P3, b : i64, c : i64, d : i64, e : i64) -> P3 {
  half : f64 = 0.5
  k := if half < 1.0 { 1 } else { 0 }
  P3(x = a + p.x + p.y * 2, y = q.x + q.y * 2 + q.z * 3, z = (b + c * 2 + d * 3 + e * 4) * k)
}

words := fn() -> u64 {
  if eight(1, 2, 3, 4, 5, 6, 7, 8) != 76 { return 1 }
  if seven(1, 2, 3, 4, 5, 6, 7) != 63 { return 2 }
  0
}
narrow := fn(k : u16) -> u64 {
  if low(-100, k, true) != -120 { return 3 }
  if low(-100, k, false) != -100 { return 4 }
  if not even(6) or even(7) { return 5 }
  0
}
pair := fn() -> u64 {
  p := P2(x = 3, y = 4)
  if sum(1, p, 2) != 227 { return 6 }
  if mix(1, 2, 3, 4, 5, p, 6) != 641 { return 7 }
  0
}
wide := fn() -> u64 {
  p := P3(x = 1, y = 2, z = 3)
  if far(5, p, 7) != 219 { return 8 }
  if p.x != 1 or p.y != 2 or p.z != 3 { return 9 }
  0
}
result := fn() -> u64 {
  a := one(4)
  if a.x != 5 { return 10 }
  b := two(9, 2)
  if b.x != 7 or b.y != 2 { return 11 }
  c := three(1, b)
  if c.x != 1 or c.y != 7 or c.z != 2 { return 12 }
  0
}
nested := fn() -> u64 {
  if sum(note(1), two(note(2), note(3)), note(4)) != 388 { return 13 }
  if seen != 1234 { return 14 }
  0
}
foreign := fn() -> u64 {
  r := legacy(1, P2(x = 2, y = 3), P3(x = 4, y = 5, z = 6), 7, 8, 9, 10)
  if r.x != 9 or r.y != 32 or r.z != 90 { return 15 }
  0
}

main := fn() -> u64 {
  mut r := words()
  if r == 0 { r = narrow(20) }
  if r == 0 { r = pair() }
  if r == 0 { r = wide() }
  if r == 0 { r = result() }
  if r == 0 { r = nested() }
  if r == 0 { r = foreign() }
  if r == 0 { 42 } else { r }
}
## expect: run 42
