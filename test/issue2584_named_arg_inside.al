## #2584 / Functions §5.2: a named call is a call wherever an expression may stand. Only some positions were walked,
## and a named call left in another one reached the back ends as a struct literal: a wrong value in an element or a
## payload, a refusal in an assignment to a field. One inside another call's array argument is in
## `issue2584_named_arg_in_array`.
mut N : u64 = 0
tick := fn() -> u64 { N = N + 1 ; N }
two := fn(a : u64, b : u64) -> u64 { a * 10 + b }
Pt := struct { x : u64, y : u64 }
Opt := enum { Val(u64), Nil }
value := fn(o : Opt, z : u64) -> u64 { match o { Opt::Val(v) => { v + z }; Opt::Nil => { z } } }
## a named call in a default, completed in the module of its function
dflt := fn(b : u64, a : u64 = two(b = 1, a = 2)) -> u64 { a + b }

main := fn() -> u64 {
  t : [u64; 2] = [two(b = 1, a = 2), 3]
  if t[0] != 21 { return 1 }
  if value(z = 1, o = Opt.Val(two(b = 1, a = 2))) != 22 { return 2 }
  ## the written order inside the element too
  u : [u64; 2] = [two(b = tick(), a = tick()), tick()]
  if u[0] != 21 or u[1] != 3 { return 3 }
  mut p := Pt(x = 0, y = 0)
  p.x = two(b = 4, a = 7)
  if p.x != 74 { return 4 }
  mut w : [u64; 2] = [1, 2]
  w[two(b = 1, a = 0)] = two(b = 5, a = 1)
  if w[1] != 15 { return 5 }
  if t[two(b = 1, a = 0)] != 3 { return 6 }
  r : [u64; 3] = [two(b = 1, a = 2); 3]
  if r[2] != 21 { return 7 }
  if dflt(b = 1) != 22 { return 8 }
  42
}
## expect: run 42
