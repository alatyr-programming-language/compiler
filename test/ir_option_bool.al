## `Option(bool)` across every place a value of an enum goes (Types §6.2, #1992): a result, a parameter, a
## local, a field, and a `match` that tells `Some(false)` from `None`. x86_64's legacy emitter answered 2: it stored
## `None` for the field `o = parse(1)`.
Hold := struct { a : u64, o : Option(bool), z : u64 }

parse := fn(k : u64) -> Option(bool) {
  if k == 0 { return Option(bool).Some(false) }
  if k == 1 { return Option(bool).Some(true) }
  Option(bool).None
}
code := fn(o : Option(bool)) -> u64 {
  match o {
    Some(b) => { if b { 2 } else { 1 } }
    None => { 3 }
  }
}
held := fn(h : Hold) -> u64 { h.a * 100 + code(h.o) * 10 + h.z }
put := fn(in out h : Hold, o : Option(bool)) { h.o = o }
both := fn(k : u64) -> Option(bool) {
  b := parse(k)?
  Option(bool).Some(not b)
}

main := fn() -> u64 {
  if code(parse(0)) != 1 or code(parse(1)) != 2 or code(parse(2)) != 3 { return 1 }
  mut h := Hold(a = 4, o = parse(1), z = 7)
  if held(h) != 427 { return 2 }
  put(h, Option(bool).None)
  if held(h) != 437 { return 3 }
  put(h, parse(0))
  if held(h) != 417 { return 4 }
  mut o : Option(bool) = Option(bool).None
  if code(o) != 3 { return 5 }
  o = parse(1)
  if code(o) != 2 { return 6 }
  if code(both(0)) != 2 or code(both(1)) != 1 or code(both(5)) != 3 { return 7 }
  42
}
## expect: run 42
