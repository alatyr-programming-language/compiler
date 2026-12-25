## An element of a `mut` module array of `bool` or of `Option(ptr(T))`, and of an array field reached through a
## pointer (Types §6.4): read, written, checked, and its neighbours untouched. Each such element is one word on
## x86_64, whatever its width.
Node := struct { v : i64 }
mut FLAG : [bool; 4] = [false; 4]
mut MIX : [bool; 3] = [true, false, true]
mut HEAD : [Option(ptr(mut Node)); 3] = [Option.None; 3]
mut DEPTH : usize = 0
Ctx := struct { n : usize, stack : [usize; 3], heads : [Option(ptr(mut Node)); 2], last : i64, name : str }
set := fn(i : usize, b : bool) { FLAG[i] = b }
get := fn(i : usize) -> bool { FLAG[i] }
bits := fn() -> u64 {
  mut r : u64 = 0
  for i in 0..4 { r = r * 2; if FLAG[usize(i)] { r = r + 1 } }
  r
}
push := fn(h : Option(ptr(mut Node))) { HEAD[DEPTH] = h; DEPTH = DEPTH + 1 }
value := fn(i : usize) -> i64 { match HEAD[i] { Some(q) => { deref(q).v }; None => { 0 - 1 } } }
## a local of the global's name shadows it
shadow := fn() -> bool { FLAG : [bool; 2] = [true, false]; FLAG[0] }
cset := fn(c : ptr(mut Ctx), v : usize, h : Option(ptr(mut Node))) {
  defer { c.n = c.n + 1 }
  c.stack[c.n] = v
  c.heads[0] = h
  c.stack[2] = v + 1
}
cget := fn(c : ptr(Ctx), i : usize) -> usize { c.stack[i] }
chead := fn(c : ptr(Ctx), i : usize) -> i64 { x := c.heads[i]; match x { Some(q) => { deref(q).v }; None => { 0 - 1 } } }
main := fn() -> i64 {
  if bits() != 0 { return 1 }
  set(1, true); set(3, true)
  if bits() != 5 or get(0) or not get(1) or get(2) { return 2 }
  set(1, false)
  if bits() != 1 { return 3 }
  if not MIX[0] or MIX[1] or not MIX[2] { return 4 }
  MIX[1] = not MIX[1]; MIX[2] = false
  if not MIX[0] or not MIX[1] or MIX[2] { return 5 }
  mut a := Node(v = 0 - 40)
  mut b := Node(v = 7)
  if value(0) != 0 - 1 { return 6 }
  push(Option(ptr(mut Node)).Some(ptr(mut a)))
  push(Option.None)
  push(Option(ptr(mut Node)).Some(ptr(mut b)))
  if value(0) != 0 - 40 or value(1) != 0 - 1 or value(2) != 7 { return 7 }
  HEAD[0] = HEAD[2]
  if value(0) != 7 or value(2) != 7 or DEPTH != 3 { return 8 }
  if not shadow() or get(0) { return 9 }
  mut c := Ctx(n = 1, stack = [5, 6, 7], heads = [Option.None, Option.None], last = 0 - 9, name = "ctx")
  cset(ptr(mut c), 60, Option(ptr(mut Node)).Some(ptr(mut a)))
  if cget(ptr(c), 0) != 5 or cget(ptr(c), 1) != 60 or cget(ptr(c), 2) != 61 { return 10 }
  if chead(ptr(c), 0) != 0 - 40 or chead(ptr(c), 1) != 0 - 1 { return 11 }
  if c.n != 2 or c.last != 0 - 9 or c.name != "ctx" { return 12 }
  42
}
## expect: run 42
