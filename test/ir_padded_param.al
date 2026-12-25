## A struct parameter whose fields are scalars, some narrower than their words (Types §6.1), by value and
## `in out`. `defer` keeps a function with the legacy emitter, so both directions of the crossing run.
Conv := struct { bytes : u64, signed : bool }
Dom := struct { finite : bool, lo : i64, hi : i64, last : bool }
Neg := struct { w : i64, small : i8 }
Log := struct { n : u64 }
widens := fn(o : Conv, p : Conv) -> bool { if o.signed == p.signed { return p.bytes >= o.bytes }; not o.signed and p.bytes > o.bytes }
key := fn(x : i64, d : Dom) -> i64 {
  if not d.finite { return 0 - 1 }
  if d.last { return d.hi - x }
  x - d.lo
}
## a negative narrow field keeps its sign, and the parameter is the callee's own
neg := fn(n : Neg) -> i64 { n.w + i64(n.small) }
legacy_neg := fn(l : ptr(mut Log), n : Neg) -> i64 { defer { l.n = l.n + 1 }; n.w * 10 + i64(n.small) }
legacy_key := fn(l : ptr(mut Log), x : i64, d : Dom) -> i64 { defer { l.n = l.n + 1 }; if d.finite and not d.last { x - d.lo } else { 0 - 9 } }
to_legacy := fn(l : ptr(mut Log), s : i8) -> i64 {
  mut n := Neg(w = 4, small = 1)
  n.small = s
  legacy_neg(l, n) + n.w
}
to_legacy_dom := fn(l : ptr(mut Log), x : i64, f : bool) -> i64 { legacy_key(l, x, Dom(finite = f, lo = 0 - 5, hi = 5, last = not f)) }
from_legacy := fn(l : ptr(mut Log), s : i8) -> i64 { defer { l.n = l.n + 1 }; n := Neg(w = 100, small = s); neg(n) }
## `in out`: the flag lands in the caller's place, and a local of the same name shadows nothing outside
mark := fn(in out d : Dom, v : i64) { d.lo = v; d.last = true; d.finite = d.lo < 0 }
marked := fn(v : i64) -> i64 {
  mut d := Dom(finite = true, lo = 1, hi = 50, last = false)
  mark(d, v)
  if d.finite and d.last and d.hi == 50 { d.lo } else { 1000 + d.lo }
}
main := fn() -> i64 {
  mut l := Log(n = 0)
  if not widens(Conv(bytes = 1, signed = true), Conv(bytes = 2, signed = true)) { return 1 }
  if widens(Conv(bytes = 4, signed = true), Conv(bytes = 8, signed = false)) { return 2 }
  if not widens(Conv(bytes = 4, signed = false), Conv(bytes = 8, signed = true)) { return 3 }
  if key(7, Dom(finite = true, lo = 0 - 3, hi = 90, last = false)) != 10 { return 4 }
  if key(7, Dom(finite = true, lo = 0 - 3, hi = 90, last = true)) != 83 { return 5 }
  if key(7, Dom(finite = false, lo = 0, hi = 0, last = true)) != 0 - 1 { return 6 }
  if neg(Neg(w = 1, small = 0 - 128)) != 0 - 127 { return 7 }
  if to_legacy(ptr(mut l), 0 - 3) != 41 or l.n != 1 { return 8 }
  if to_legacy_dom(ptr(mut l), 7, true) != 12 or to_legacy_dom(ptr(mut l), 7, false) != 0 - 9 { return 9 }
  if from_legacy(ptr(mut l), 0 - 60) != 40 or l.n != 4 { return 10 }
  if marked(0 - 4) != 0 - 4 or marked(6) != 1006 { return 11 }
  42
}
## expect: run 42
