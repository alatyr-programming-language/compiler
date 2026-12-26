## #1992: the definition of an `@abi(c)` function (Functions §6.1, FN-9) is emitted from the shared IR on
## x86_64, with its parameters and result in the System V places a foreign caller uses. The callers here
## stay legacy, which places the arguments on its own, so a wrong place answers its own code.
##   * `eight`: six registers, then two words of the caller's stack area;
##   * `narrow`: parameters below a word, whose upper bits the caller does not promise;
##   * `mix`: a two-word struct with one register left goes to the stack whole, and the scalar after it
##     still takes that register;
##   * `far`: a three-word struct lies in the caller's stack area and takes no register;
##   * `one`, `two`, `three`: a struct result in %rax, in %rax:%rdx, and through the hidden pointer, which
##     moves the parameters by one register;
##   * `set`, `bump`: an `out` / `in out` struct is the caller's address in one register, whatever its
##     size (Functions §4.1), and the parameters after it keep their places.
P1 := struct { x : i64 }
P2 := struct { x : i64, y : i64 }
P3 := struct { x : i64, y : i64, z : i64 }
M2 := struct { mut x : i64, mut y : i64 }
M3 := struct { mut x : i64, mut y : i64, mut z : i64 }

@export("irc_eight") eight := @abi(c) fn(a : i64, b : i64, c : i64, d : i64, e : i64, f : i64, g : i64, h : i64) -> i64 {
  a + b * 2 + c * 3 + d * 4 + e * 5 + f * 6 + g * 7 - h * 8
}
@export("irc_narrow") narrow := @abi(c) fn(a : i8, b : u16, c : bool) -> i64 {
  if c { i64(a) * 2 + i64(b) } else { 0 }
}
@export("irc_mix") mix := @abi(c) fn(a : i64, b : i64, c : i64, d : i64, e : i64, p : P2, f : i64) -> i64 {
  a + b + c + d + e + p.x * 10 - p.y + f * 100
}
@export("irc_far") far := @abi(c) fn(a : i64, p : P3, b : i64) -> i64 { a + p.x * 10 + p.y * 100 - p.z + b }
@export("irc_one") one := @abi(c) fn(k : i64) -> P1 { P1(x = k + 1) }
@export("irc_two") two := @abi(c) fn(k : i64, m : i64) -> P2 { P2(x = k - m, y = m) }
@export("irc_three") three := @abi(c) fn(k : i64, p : P2) -> P3 { P3(x = k, y = p.x, z = p.y) }

@export("irc_set") set := @abi(c) fn(out p : M2, k : i64) { p = M2(x = k, y = k + 1) }
@export("irc_bump") bump := @abi(c) fn(a : i64, in out p : M2, in out q : M3, b : i64) -> i64 {
  p.y = p.x + a
  q.z = q.z + b
  p.x + q.y
}

main := fn() -> u64 {
  if eight(1, 2, 3, 4, 5, 6, 7, 8) != 76 { return 1 }
  n : i8 = 0 - 100
  w : u16 = 65535
  if narrow(n, w, true) != 65335 { return 2 }
  if mix(1, 2, 3, 4, 5, P2(x = 6, y = 7), 8) != 868 { return 3 }
  if far(1, P3(x = 2, y = 3, z = 4), 5) != 322 { return 4 }
  a := one(4)
  if a.x != 5 { return 5 }
  b := two(9, 4)
  if b.x != 5 or b.y != 4 { return 6 }
  c := three(1, P2(x = 2, y = 3))
  if c.x != 1 or c.y != 2 or c.z != 3 { return 7 }
  mut p := M2(x = 3, y = 4)
  set(p, 5)
  if p.x != 5 or p.y != 6 { return 8 }
  mut q := M3(x = 1, y = 2, z = 3)
  if bump(10, p, q, 20) != 7 { return 9 }
  if p.x != 5 or p.y != 15 or q.x != 1 or q.y != 2 or q.z != 23 { return 10 }
  42
}
## expect: run 42
