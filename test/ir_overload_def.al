## #1992: a member of a NON-generic overload set (Functions §1.4) is emitted from the shared IR on x86_64,
## under the label `emit_fn` gives it: the mangled name and the member's signature suffix. Its callers here
## stay legacy (an IR-built call to an overload set is refused, `ECallOverload`), so a label that drifted
## from the legacy one would not link, and a member bound to the wrong body answers its own code.
##   * `w`: told apart by the width and the signedness of one parameter, each doing arithmetic only its
##     own type gets right (Types §9.1): `200 / 100` is 2 for `u8`, and `-56 / 8` is -7 for `i8`;
##   * `s`: told apart by the SECOND parameter, and by a struct against a scalar;
##   * `big`: a struct result of eight words, which the member writes through the hidden result pointer.
P := struct { x : u64, y : u64 }
W := struct { a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, h : u64 }
w := fn(a : u8) -> u8 { a / 100 }
w := fn(a : i8) -> i8 { a / 8 }
w := fn(a : u64) -> u64 { a / 1000 }
s := fn(a : u64, b : u64) -> u64 { a - b }
s := fn(a : u64, b : P) -> u64 { a + b.x * 10 + b.y }
s := fn(a : u64, b : bool) -> u64 { if b { a } else { 0 } }
big := fn(k : u64) -> W { W(a = k, b = 2, c = 3, d = 4, e = 5, f = 6, g = 7, h = k + 1) }
big := fn(k : u32) -> W { W(a = 1, b = 2, c = 3, d = 4, e = 5, f = 6, g = 8, h = u64(k)) }
main := fn() -> u64 {
  a : u8 = 200
  b : i8 = 0 - 56
  c : u64 = 5000
  k : u64 = 9
  n : u32 = 8
  t : bool = true
  if w(a) != 2 { return 1 }
  if w(b) != 0 - 7 { return 2 }
  if w(c) != 5 { return 3 }
  if s(k, k) != 0 { return 4 }
  p := P(x = 3, y = 4)
  if s(k, p) != 43 { return 5 }
  if s(k, t) != 9 { return 6 }
  r := big(k)
  if r.a != 9 or r.g != 7 or r.h != 10 { return 7 }
  q := big(n)
  if q.a != 1 or q.g != 8 or q.h != 8 { return 8 }
  42
}
## expect(x86_64): run 42
