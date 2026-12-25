## Epic #1992 — a struct literal that gives a run of `Option(ptr(T))` cells, one pointer word each (Types
## §6.2): the fill `[Option.None; N]` and a cell per element, the fields around the run intact.
## expect: run 42
Node := struct { v : usize }
Ctx := struct { n : usize, head : [Option(ptr(mut Node)); 4], tail : usize }
total := fn(cx : ptr(mut Ctx)) -> usize {
  mut s : usize = 0
  mut i : usize = 0
  while i < 4 { match cx.head[i] { Some(q) => { s = s + deref(q).v }; None => { s = s + 1 } }; i = i + 1 }
  s
}
fill := fn(k : usize) -> usize {
  mut c := Ctx(n = k, head = [Option.None; 4], tail = 9)
  total(ptr(c)) + c.n + c.tail
}
main := fn() -> i32 {
  if fill(3) != 16 { return 1 }
  mut a := Node(v = 10)
  mut b := Node(v = 20)
  mut c := Ctx(n = 1, head = [Option.Some(ptr(a)), Option.None, Option.Some(ptr(b)), Option.None], tail = 5)
  if total(ptr(c)) != 32 or c.n != 1 or c.tail != 5 { return 2 }
  42
}
