## `deref(<pointer expression>) = v` and `deref(<pointer expression>).f = v` (Memory §1.6 "Store", OP-13): the
## pointer is evaluated once, before the value, and the value lands in the pointee itself. The pointer is a
## call's result, a `match` payload, an inferred local, or a pointer field. `Big` holds a view, so it is not
## laid out whole through a pointer: its leading word fields are still stored in place.
Cell := struct { v : i64, next : Option(ptr(mut Cell)) }
Big := struct { a : i64, link : Option(ptr(mut Cell)), b : u8, ok : bool, tail : str }
Ev := enum { Off, On(i64), Two(i64, u64) }
Slot := struct { ns : usize, kind : u8, mode : u8, at : usize, on : bool }
Log := struct { n : u64 }
bump := fn(l : ptr(mut Log), by : u64) -> i64 { l.n = l.n * 10 + by; i64(by) }
pick := fn(l : ptr(mut Log), c : ptr(mut Cell)) -> ptr(mut Cell) { t := bump(l, 1); c }
same := fn(e : ptr(mut Ev)) -> ptr(mut Ev) { e }
## the place first, then the value: the log reads 12
order := fn(l : ptr(mut Log), c : ptr(mut Cell)) { deref(pick(l, c)).v = bump(l, 2) - 9 }
whole := fn(l : ptr(mut Log), c : ptr(mut Cell), n : Option(ptr(mut Cell))) { deref(pick(l, c)) = Cell(v = 0 - 5, next = n) }
## the pointer a payload binds, stored through whole and by field; the outer `q` is shadowed
payload := fn(o : Option(ptr(mut Cell)), q : ptr(mut Cell)) {
  match o {
    Some(q) => { deref(q).v = deref(q).v * 2; deref(q).next = Option.None }
    None => { deref(q).v = 77 }
  }
}
## the value reads the pointee it replaces
infer := fn(e : ptr(mut Ev)) {
  p : ptr(mut Ev) = same(e)
  match deref(p) {
    Ev::Off => { deref(p) = Ev.On(0 - 3) }
    Ev::On(x) => { deref(p) = Ev.Two(x - 1, 4) }
    Ev::Two(x, y) => { deref(p) = Ev.Off }
  }
}
score := fn(e : ptr(mut Ev)) -> i64 {
  match deref(e) { Ev::Off => { 1000 }; Ev::On(x) => { x }; Ev::Two(x, y) => { x * 10 - i64(y) } }
}
## an inferred pointer local
twice := fn(c : ptr(mut Cell)) { p := c; deref(p).v = deref(p).v + deref(p).v; deref(p) = Cell(v = deref(p).v, next = Option.None) }
id := fn(b : ptr(mut Big)) -> ptr(mut Big) { b }
big := fn(b : ptr(mut Big), c : ptr(mut Cell)) {
  deref(id(b)).a = 0 - 7
  deref(id(b)).b = 255
  deref(id(b)).ok = true
  b.link = Option(ptr(mut Cell)).Some(c)
}
## `defer` in scope: it runs after the stores
later := fn(l : ptr(mut Log), c : ptr(mut Cell)) { defer { c.v = c.v - 100 }; order(l, c) }
## `kind` and `mode` share a word: the pointee is stored as its whole §6.1 image
slot := fn(s : ptr(mut Slot)) -> ptr(mut Slot) { s }
reslot := fn(s : ptr(mut Slot), x : Slot, k : u8) { deref(slot(s)) = x; deref(slot(s)) = Slot(ns = x.ns * 3, kind = k, mode = x.mode, at = x.at + 1, on = not x.on) }
link_v := fn(b : ptr(Big)) -> i64 { match b.link { Some(q) => { deref(q).v }; None => { 0 } } }
main := fn() -> i64 {
  mut l := Log(n = 0)
  mut c2 := Cell(v = 20, next = Option.None)
  mut c1 := Cell(v = 10, next = Option.None)
  order(ptr(mut l), ptr(mut c1))
  if l.n != 12 or c1.v != 0 - 7 { return 1 }
  whole(ptr(mut l), ptr(mut c1), Option(ptr(mut Cell)).Some(ptr(mut c2)))
  if l.n != 121 or c1.v != 0 - 5 { return 2 }
  payload(c1.next, ptr(mut c1))
  if c2.v != 40 or c1.v != 0 - 5 { return 3 }
  payload(Option.None, ptr(mut c1))
  if c1.v != 77 or c2.v != 40 { return 4 }
  twice(ptr(mut c1))
  if c1.v != 154 { return 12 }
  mut e : Ev = Ev.Off
  infer(ptr(mut e))
  if score(ptr(mut e)) != 0 - 3 { return 5 }
  infer(ptr(mut e))
  if score(ptr(mut e)) != 0 - 44 { return 6 }
  infer(ptr(mut e))
  if score(ptr(mut e)) != 1000 { return 7 }
  mut b := Big(a = 1, link = Option.None, b = 3, ok = false, tail = "tail")
  big(ptr(mut b), ptr(mut c2))
  if b.a != 0 - 7 { return 8 }
  if b.b != 255 or not b.ok { return 9 }
  if link_v(ptr(b)) != 40 { return 10 }
  if b.tail.len != 4 or b.tail != "tail" { return 11 }
  mut z := Slot(ns = 1, kind = 2, mode = 3, at = 4, on = true)
  reslot(ptr(mut z), Slot(ns = 9, kind = 8, mode = 250, at = 70, on = false), 200)
  if z.ns != 27 or z.kind != 200 or z.mode != 250 or z.at != 71 or not z.on { return 14 }
  later(ptr(mut l), ptr(mut c2))
  if l.n != 12112 or c2.v != 0 - 107 { return 13 }
  42
}
## expect: run 42
