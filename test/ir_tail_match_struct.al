## #2315 / Control Flow §3: a struct or `str` result that is the value of a tail `match` or `if`: each
## branch returns its own value, and a branch that diverges returns none.
## expect: run 42
P1 := struct { a : u64 }
P3 := struct { a : u64, b : u64, c : u64 }
O := enum { Has(u64), Not }

three := fn(k : u64) -> P3 {
  match k {
    0 => P3(a = 1, b = 2, c = 3)
    1 => if k == 1 { P3(a = 4, b = 5, c = 6) } else { panic("three: no such case") }
    _ => panic("three: no such case")
  }
}
pick := fn(b : bool, x : P1, y : P1) -> P1 { return if b { x } else { y } }
held := fn(k : u64, d : P1) -> P1 {
  mut o := O.Not
  if k != 0 { o = O.Has(k) }
  match o { Has(v) => P1(a = v); Not => d }
}
name := fn(k : u64) -> str { match k { 0 => "zero"; _ => "other" } }

main := fn() -> u8 {
  z := three(0)
  if z.a + z.b + z.c != 6 { return 1 }
  t := three(1)
  if t.a != 4 or t.b != 5 or t.c != 6 { return 2 }
  a := P1(a = 7)
  b := P1(a = 9)
  p := pick(true, a, b)
  q := pick(false, a, b)
  if p.a != 7 or q.a != 9 { return 3 }
  h := held(9, a)
  n := held(0, a)
  if h.a != 9 or n.a != 7 { return 4 }
  if name(0) != "zero" or name(3) != "other" { return 5 }
  42
}
