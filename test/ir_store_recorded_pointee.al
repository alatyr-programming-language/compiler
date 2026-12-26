## Epic #1992, #1994 — a store through a pointer whose declaration does not spell the pointee (`slot := f(T, …)`)
## takes the type sema recorded for the pointer, and `size`/`align` of an enum are its layout's, each in an
## instance and in an ordinary function. `check_ir_took` pins that the shared IR builds them.
##
## Parent f72df5a3 (x86_64): the same answers from the legacy emitter; `put` at `Kind`, `area` and `last` were not built.
Kind := enum { A(u64), B }
Wide := enum { P(u64, u64), Q }
at := fn(T : type, p : ptr(mut u8), i : usize) -> ptr(mut T) {
  return unchecked bitcast(ptr(mut T), bitcast(usize, p) + i * size(T))
}
put := fn(T : type, p : ptr(mut u8), i : usize, x : T) -> usize {
  slot := at(T, p, i)
  deref(slot) = x
  return size(T)
}
area := fn() -> usize { return size(Kind) * 100 + size(Wide) * 2 + align(Wide) }
last := fn(p : ptr(mut u8)) -> u64 {
  slot := at(u64, p, 3)
  deref(slot) = 5
  return deref(at(u64, p, 3))
}
main := fn() -> u64 {
  mut words : [8]u64 = [0 ; 8]
  p := unchecked bitcast(ptr(mut u8), ptr(mut words))
  if put(u16, p, 1, 0x1234) != 2 { return 1 }
  if words[0] != 0x12340000 { return 2 }
  if put(u32, p, 3, 9) != 4 { return 3 }
  if words[1] != 0x900000000 { return 4 }
  if put(Kind, p, 1, Kind.A(7)) != 16 { return 5 }
  k := deref(at(Kind, p, 1))
  got := match k { Kind::A(v) => { v } Kind::B => { 0 } }
  if got != 7 { return 6 }
  if area() != 1656 { return 7 }
  if last(p) != 5 { return 8 }
  return 42
}
## expect: run 42
