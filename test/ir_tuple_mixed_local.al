## Epic #1992 — a local of a tuple type whose components have different types (Types §6.1) is built by the
## shared IR. `narrow` mixes widths, so a wrong offset or width shows; `nested` holds a struct;
## `tagged` matches an enum component. `check_ir_took` pins the three.
##
## Parent 506b2a41 (x86_64): the same answer from the legacy emitter; all three functions were refused.
## expect: run 42
Pt := struct { x : u64, y : u64 }
Col := enum { R, G(u64) }
narrow := fn(k : u8) -> u64 {
  mut t : (u8, u64, u16, bool) = (k, 1000, 300, true)
  t.0 = unchecked (t.0 + 250)
  t.2 = t.2 + 5
  mut r := u64(t.0) + t.1 + u64(t.2)
  if t.3 { r = r + 1 }
  r
}
nested := fn(k : u64) -> u64 {
  t : (u8, Pt, u64) = (7, Pt(x = k, y = 2), 9)
  u64(t.0) + t.1.x * 100 + t.1.y * 10 + t.2
}
tagged := fn(k : u64) -> u64 {
  t : (Col, u64) = (Col.G(k), 2)
  match t.0 { G(v) => { v + t.1 }; R => { 0 } }
}
main := fn() -> u64 {
  if narrow(10) != 1310 { return 1 }
  if nested(5) != 536 { return 2 }
  if tagged(40) != 42 { return 3 }
  42
}
