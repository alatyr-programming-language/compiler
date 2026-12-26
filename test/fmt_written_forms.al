## expect: run 42
## Forms fmt once rewrote into another text: an OR-pattern of a statement match, a `return` without a
## value, and the operand of `unchecked` as its author delimited it.
E := enum { A, B, C, D }
G : u64 = 40
mut SEEN : u64 = 0
note := fn(e : E) {
  match e {
    A | B => { SEEN += 1; SEEN += 1 }
    C | D => {}
  }
  if SEEN > 1 { return }
  SEEN = 9
}
main := fn() -> u64 {
  note(E.B)
  a := unchecked G + 0
  b := unchecked { G }
  c := unchecked (G + 0)
  if a != b or b != c { return 1 }
  G + SEEN
}
