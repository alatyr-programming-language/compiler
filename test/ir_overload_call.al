## #1992: a call to an overload set (Functions §1.4) is built in the shared IR on x86_64: the one member the
## arguments fit, called under its signature suffix. A member bound wrongly answers another member's code.
##   * `scalars`: told apart by width, sign, `bool`, `str` and a pointer;
##   * `places`: an `in out` member beside a by-value one, a brand beside its representation;
##   * `aggs`: a struct result of each width, bound without an annotation, and a set called on its own result;
##   * `order`: arguments evaluated once, left to right;
##   * `scoped`: a parameter that shadows a module value of another type;
##   * `each`: a loop variable, a match binding, a field and an element as the argument;
##   * `inst`: an instance selects by its type argument, not by the parameter's name.
A := struct { v : u64 }
B := struct { v : u64, w : u64 }
M := brand(u64)
f := fn(x : u64) -> u64 { x + 1 }
f := fn(x : i64) -> u64 { if x < 0 { 2 } else { 3 } }
f := fn(x : u8) -> u64 { u64(x) + 4 }
f := fn(x : bool) -> u64 { if x { 5 } else { 6 } }
f := fn(x : str) -> u64 { u64(x.len) + 7 }
f := fn(x : ptr(u64)) -> u64 { deref(x) + 8 }
p := fn(in out x : u64) -> u64 { x = x + 1; x }
p := fn(x : bool) -> u64 { 7 }
q := fn(x : M) -> u64 { 1 }
q := fn(x : u64) -> u64 { 2 }
g := fn(a : A) -> A { A(v = a.v + 1) }
g := fn(b : B) -> B { B(v = b.w, w = b.v) }
h := fn(a : u64, b : A) -> u64 { a * 10 + b.v }
h := fn(a : u64, b : B) -> u64 { a * 10 + b.w }
mut LOG : u64 = 0
n := fn(x : u64) -> u64 { LOG = LOG * 10 + x; x }
flag : bool = true
scalars := fn(a : u64, b : i64, c : u8, d : bool, s : str) -> u64 { f(a) * 10000 + f(b) * 1000 + f(c) * 100 + f(d) * 10 + f(s) }
places := fn() -> u64 {
  mut c : u64 = 4
  r := p(c)
  m := M(3)
  c * 1000 + r * 100 + q(m) * 10 + q(c)
}
aggs := fn() -> u64 {
  x := g(A(v = 1))
  y := g(B(v = 2, w = 3))
  z := g(g(y))
  x.v * 10000 + y.v * 1000 + y.w * 100 + z.v * 10 + z.w
}
order := fn() -> u64 { h(n(1), A(v = n(2))) + h(n(3), B(v = n(4), w = n(5))) }
scoped := fn(flag : i64) -> u64 { f(flag) }
unscoped := fn() -> u64 { f(flag) }
each := fn(o : Option(u64), b : B) -> u64 {
  mut t : u64 = 0
  xs : [u64; 2] = [10, 20]
  for i in 0..3 { t += f(u64(i)) }
  t += f(b.w) + f(xs[1])
  match o { Some(v) => { t += f(v) }; None => {} }
  t
}
inst := fn(T : type, u8x : T) -> u64 { f(u8x) }
main := fn() -> u64 {
  if scalars(0, 0 - 1, 1, true, "a") != 12558 { return 1 }
  if places() != 5512 { return 2 }
  if aggs() != 23232 { return 3 }
  if order() != 47 or LOG != 12345 { return 4 }
  if scoped(0 - 5) != 2 or unscoped() != 5 { return 5 }
  if each(Option(u64).Some(2), B(v = 0, w = 7)) != 38 { return 6 }
  if inst(u64, 5) != 6 or inst(u8, 5) != 9 { return 7 }
  mut c : u64 = 1
  if f(ptr(c)) != 9 { return 8 }
  42
}
## expect(x86_64): run 42
