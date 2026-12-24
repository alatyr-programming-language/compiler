## #1657 control: a source whose type the name alone does not settle is not judged, so the first error is the
## last binding's, at line 27. An overloaded callee may be the overload that returns the annotated instance
## (Functions §1.4), and a module-level name whose inner binding has ended is not that binding any more
## (Declarations §6.1). Refusing either names an earlier line.

over := fn(x : u64) -> Option(u64) { return Option(u64).Some(x) }
over := fn(x : u8) -> Option(u8) { return Option(u8).Some(x + 1) }
mk := fn(x : u64) -> Option(u64) { return Option(u64).Some(x) }
g : Option(u64) = Option(u64).Some(7)
main := fn() -> u64 {
  k : u8 = 1
  mut r : u64 = 33
  n : Option(u8) = over(k)
  match n {
    Some(v) => { r += u64(v) }
    None => { return 1 }
  }
  if r > 0 {
    g : Option(u8) = Option(u8).Some(0)
    match g {
      Some(v) => { r += u64(v) }
      None => { return 2 }
    }
  }
  h : Option(u64) = g

  e : Option(u8) = mk(1)
  return r
}
## expect: reject "type mismatch" "at line 27"
