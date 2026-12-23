## A result of more than eight words between two IR-built functions (`aarch64-ir`, #2194): written through
## the address the caller passes in x8. The callee keeps that address over its own calls.
S9 := struct { a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, h : u64, i : u64 }
## every word differs, so a dropped, shifted or repeated one changes the sum
mk := fn(n : u64) -> S9 {
  S9(a = n, b = n + 1, c = n + 2, d = n + 3, e = n + 4, f = n + 5, g = n + 6, h = n + 7, i = n + 8)
}
## the callee makes a wide call of its own (which sets x8) before it returns
step := fn(s : S9) -> S9 {
  t := mk(s.i)
  S9(a = t.i, b = s.a, c = t.a, d = s.b, e = s.c, f = s.d, g = s.e, h = s.f, i = s.g)
}
## a ninth argument word on the stack beside the wide result
n9 := fn(a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, h : u64, i : u64) -> S9 {
  S9(a = i, b = h, c = g, d = f, e = e, f = d, g = c, h = b, i = a)
}
same := fn(T : type, v : T) -> T { v }
## a result assigned over the argument it was computed from
over := fn() -> bool {
  mut s := mk(1)
  s = step(s)
  s.a == 17 and s.b == 1 and s.c == 9 and s.i == 7
}
## a field read off the result with no local for it
part := fn() -> u64 { mk(20).h }
main := fn() -> u64 {
  ## discarded: the callee still writes its result somewhere of the caller's
  keep := 5
  mk(100)
  if keep != 5 { return 1 }
  s := mk(1)
  if s.a != 1 or s.e != 5 or s.i != 9 { return 2 }
  if not over() { return 3 }
  if part() != 27 { return 4 }
  r := n9(1, 2, 3, 4, 5, 6, 7, 8, 9)
  if r.a != 9 or r.b != 8 or r.i != 1 { return 5 }
  g := same(S9, r)
  if g.a != 9 or g.d != 6 or g.i != 1 { return 6 }
  42
}
## expect: run 42
