## Epic #1992 — a local of a tuple type whose components have one type (Types §6.1) is built by the shared
## IR: it lies in storage as an array of that many elements. `words` reads and writes 8-byte components,
## `narrow` narrow ones, whose wrap at 8 bits a wider component would miss, `pairs` struct ones.
## `check_ir_took` pins the three.
##
## Parent 53a56806 (x86_64): the same answer from the legacy emitter; all three functions were refused.
## expect: run 42
Pt := struct { x : u64, y : u64 }
words := fn(k : u64) -> u64 {
  mut t : (u64, u64, u64) = (k, 20, 30)
  t.1 = t.2 - k
  t.0 + t.1 + t.2
}
narrow := fn(k : u8) -> u64 {
  mut t : (u8, u8, u8) = (1, k, 3)
  t.1 = unchecked (t.1 + 250)
  u64(t.0) + u64(t.1) + u64(t.2)
}
pairs := fn(k : u64) -> u64 {
  t : (Pt, Pt) = (Pt(x = k, y = 2), Pt(x = 3, y = 4))
  t.0.x * 10 + t.0.y + t.1.x + t.1.y
}
main := fn() -> u64 {
  if words(10) != 60 { return 1 }
  if narrow(10) != 8 { return 2 }
  if pairs(5) != 59 { return 3 }
  42
}
