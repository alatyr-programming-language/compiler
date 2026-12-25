## A struct result with a `str` field (its `{ptr, len}` pair, Types §7) or an `Option(usize)` one (tag and
## payload), received by a caller and read by field. `defer` keeps a function with the legacy emitter, so
## both directions of the crossing run.
Pair := struct { lo : str, hi : str }
Row := struct { id : i64, name : str, on : bool }
Hits := struct { hits : usize, last : Option(usize) }
Log := struct { n : u64 }
bounds := fn(name : str) -> Pair {
  if name == "i8" { return Pair(lo = "-129", hi = "128") }
  if name == "" { return Pair(lo = name, hi = "") }
  Pair(hi = "256", lo = "-1")
}
row := fn(i : i64) -> Row { if i < 0 { return Row(id = i, name = "neg", on = false) }; Row(id = i * 2, name = "row", on = true) }
scan := fn(n : usize, k : usize) -> Hits {
  mut last : Option(usize) = Option(usize).None
  mut hits : usize = 0
  mut i : usize = 0
  while i < n { if i % k == 0 { hits += 1; last = Option(usize).Some(i) }; i += 1 }
  Hits(hits = hits, last = last)
}
last_of := fn(h : Hits, d : usize) -> usize { x : Option(usize) = h.last; match x { Some(v) => { v }; None => { d } } }
wide := fn(n : usize, k : usize) -> usize { h := scan(n, k); h.hits * 100 + last_of(h, 7) }
span := fn(name : str) -> usize { b := bounds(name); b.lo.len * 10 + b.hi.len }
low := fn(name : str) -> str { b := bounds(name); b.lo }
named := fn(i : i64, want : str) -> i64 {
  r := row(i)
  nm : str = r.name
  if nm != want { return 0 - 1000 }
  if r.on { r.id } else { r.id - 1 }
}
legacy_bounds := fn(l : ptr(mut Log), s : str) -> Pair { defer { l.n = l.n + 1 }; Pair(lo = s, hi = "xyz") }
legacy_hits := fn(l : ptr(mut Log), n : usize) -> Hits { defer { l.n = l.n + 1 }; Hits(hits = n, last = Option(usize).Some(n * 3)) }
from_legacy := fn(l : ptr(mut Log), s : str) -> bool { b := legacy_bounds(l, s); h := legacy_hits(l, 5); b.lo == s and b.hi == "xyz" and h.hits == 5 }
to_legacy := fn(l : ptr(mut Log)) -> i64 { defer { l.n = l.n + 1 }; r := row(0 - 8); if r.name == "neg" and not r.on { r.id } else { 0 } }
main := fn() -> i64 {
  mut l := Log(n = 0)
  if low("i8") != "-129" or low("u8") != "-1" or low("") != "" { return 1 }
  if named(21, "row") != 42 or named(0 - 7, "neg") != 0 - 8 { return 2 }
  if wide(10, 4) != 308 or wide(0, 4) != 7 { return 3 }
  if span("i8") != 43 or span("u8") != 23 or span("") != 0 { return 4 }
  if not from_legacy(ptr(mut l), "ab") or l.n != 2 { return 5 }
  if to_legacy(ptr(mut l)) != 0 - 8 or l.n != 3 { return 6 }
  42
}
## expect: run 42
