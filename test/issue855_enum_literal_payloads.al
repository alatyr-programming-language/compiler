## #855: match an enum literal directly, beyond the single-word payload that
## issue855_enum_literal_match.al holds: a multi-word payload, and the folded `Option(ptr(T))` in both
## of its variants (Control Flow §5: the scrutinee is any expression).
F := enum { X(u64, u64, u64), Y }

multi := fn() -> u64 {
  match F.X(10, 20, 12) { X(a, b, c) => { return a + b + c }; Y => { return 1 } }
  2
}

folded_some := fn() -> u64 {
  v : u64 = 42
  match Option(ptr(u64)).Some(ptr(v)) { Some(p) => { return deref(p) }; None => { return 3 } }
  4
}

folded_none := fn() -> u64 {
  match Option(ptr(u64)).None { Some(p) => { return deref(p) }; None => { return 42 } }
  5
}

main := fn() -> u64 {
  if multi() != 42 { return 11 }
  if folded_some() != 42 { return 12 }
  if folded_none() != 42 { return 13 }
  42
}
## expect: run 42
