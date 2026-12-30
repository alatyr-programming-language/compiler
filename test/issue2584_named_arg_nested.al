## #2584 / Functions §5.1, §5.2: a named call in a tuple literal, a nested array and a repeated element. Beside a default:
## an element of a nested array, one at each position of a loop, and the comparison of an enum's variant, none of which
## a default can change. The first three compiled to a wrong value or were refused, the last three were refused.
## Then `==` of two `Pt`, a function of this program with an effect (Types §5.3): two of them run in the order written.
## `t[1][1]` equals `t[1][0]` on purpose: aarch64 reads the one for the other (#2612), which is not tested here.
seven := fn() -> u64 { 7 }
two := fn(a : u64, b : u64) -> u64 { a * 10 + b }
num := fn(a : u64 = seven(), b : u64) -> u64 { a * 10 + b }
Color := enum { Red, Blue }
flag := fn(a : u64 = seven(), b : bool) -> u64 { if b { a * 10 + 2 } else { a } }

Pt := struct { x : u64 }
mut N : u64 = 0
== := fn(p : Pt, q : Pt) -> bool { N = N * 10 + p.x ; p.x == q.x }
ran := fn(a : bool, b : bool) -> u64 { if a and b { N } else { 0 } }

main := fn() -> u64 {
  p : (u64, u64) = (two(b = 1, a = 2), 3)
  if p.0 != 21 or p.1 != 3 { return 1 }
  q : [[u64; 2]; 2] = [[two(b = 1, a = 2), 1], [2, 3]]
  if q[0][0] != 21 { return 2 }
  r : [u64; 3] = [two(b = 1, a = 2); 3]
  if r[2] != 21 { return 3 }
  t : [[u64; 2]; 2] = [[1, 9], [2, 2]]
  if num(b = t[1][0]) != 72 { return 4 }
  mut sum : u64 = 0
  for i in 0..3 { sum = sum + num(b = r[i]) }
  if sum != 273 { return 7 }
  e := Color.Blue
  if flag(b = e == Color.Blue) != 72 { return 5 }
  x := Pt(x = 1)
  y := Pt(x = 2)
  if ran(b = y == y, a = x == x) != 21 { return 6 }
  42
}
## expect: run 42
