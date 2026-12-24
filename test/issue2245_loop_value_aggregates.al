## expect: run 42
## #2245, Control Flow §7.2: a `break` value of any type is the value loop's value whole: a struct from a
## call, a local, an element, a value `if` and an `unchecked`; an enum with and without a payload; a `str`
## literal, chosen by an `if`. A returned loop gives a struct and an enum. Before, most failed at the
## linker, and the returned ones answered 0 and 1.

P := struct { a : u64, b : u64 }
E := enum { A, B }
One := struct { n : u64 }
mk := fn(x : u64) -> P { P(a = x, b = 2) }
me := fn(x : u64) -> E { if x == 1 { return E.A } ; return E.B }
one := fn(x : u64) -> One { One(n = x) }
ret_p := fn(x : u64) -> P { return loop { break mk(x) } }
ret_e := fn(x : u64) -> E { return loop { break me(x) } }
main := fn() -> u64 {
  p : P = loop { break mk(40) }
  if p.a + p.b != 42 { return 1 }
  k : u64 = 1
  q : P = loop { break if k == 1 { mk(30) } else { mk(1) } }
  if q.a + q.b != 32 { return 2 }
  r : P = loop { break unchecked mk(50) }
  if r.a + r.b != 52 { return 3 }
  t : P = loop {
    ps : [P; 2] = [P(a = 1, b = 1), P(a = 20, b = 3)]
    break ps[1]
  }
  if t.a + t.b != 23 { return 4 }
  u := ret_p(7)
  if u.a + u.b != 9 { return 5 }
  o : One = loop { break one(6) }
  if o.n != 6 { return 6 }
  s : str = loop { break "abcdef" }
  if s.len != 6 { return 7 }
  v : str = loop { break if k == 2 { "abcdef" } else { "de" } }
  if v.len != 2 { return 8 }
  e : Option(u64) = loop { break Option(u64).Some(9) }
  w : u64 = match e { Some(x) => x None => 0 }
  if w != 9 { return 9 }
  z := loop { break E.B }
  zc : u64 = match z { A => 1 B => 0 }
  if zc != 0 { return 10 }
  match ret_e(2) { A => { 11 } B => { 42 } }
}
