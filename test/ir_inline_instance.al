## Epic #1992, #1994 — an `@inline` generic is substituted at its call sites (Codegen §3.5 item 3), in a plain function and in
## an instance: its own locals never meet the caller's of the same name, each argument is evaluated once,
## and a body with a checked operation keeps its check.
## `check_ir_took` pins that the shared IR builds every function here, and that no call of one is left.
##
## Parent 2b10103d (x86_64): the same answer from the legacy emitter; `plain` and `read` were not built.
## expect: run 42
Quad := struct { a : u64, b : u64, c : u64, d : u64 }
Pair := struct { x : u64, y : u64 }
Box := struct { p : usize, n : usize }

## Its body holds locals named as the callers' (`q`, `r`).
@inline base_of := fn(T : type, b : ptr(Box)) -> ptr(mut T) {
  q := deref(b).p
  r := unchecked bitcast(ptr(mut T), q)
  return r
}
## An `@inline` that calls another, at its own type parameter; an aggregate result at `Pair`.
@inline slot := fn(T : type, b : ptr(Box), i : usize) -> T {
  q := base_of(T, b)
  e := unchecked bitcast(ptr(mut T), bitcast(usize, q) + i * size(T))
  return deref(e)
}
@inline plus := fn(T : type, x : T, q : u64) -> u64 { r := q + 1; r * 2 }
@inline put := fn(T : type, p : ptr(mut T), x : T) { deref(p) = x }

read := fn(T : type, b : ptr(Box), i : usize) -> T {
  q : usize = i
  e := unchecked bitcast(ptr(mut T), bitcast(usize, base_of(T, b)) + q * size(T))
  return deref(e)
}
next := fn(p : ptr(mut u64)) -> u64 {
  deref(p) = deref(p) + 1
  return deref(p)
}
plain := fn(b : ptr(Box)) -> u64 {
  q : u64 = 7
  r : u64 = 8
  mut n : u64 = 0
  p := slot(Pair, b, 1)
  if p.x != 30 or p.y != 40 { return 1 }
  if plus(u8, 3, next(ptr(mut n))) != 4 or n != 1 { return 2 }
  put(u64, ptr(mut n), 5)
  if n != 5 or q != 7 or r != 8 { return 3 }
  return slot(u64, b, 3)
}
main := fn() -> u64 {
  mut s := Quad(a = 10, b = 20, c = 30, d = 40)
  b := Box(p = unchecked bitcast(usize, ptr(mut s)), n = 4)
  if read(u64, ptr(b), 2) != 30 { return 4 }
  if read(u8, ptr(b), 8) != 20 { return 5 }
  if plain(ptr(b)) != 40 { return plain(ptr(b)) }
  return read(u64, ptr(b), 3) + 2
}
