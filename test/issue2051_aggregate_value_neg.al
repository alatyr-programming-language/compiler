## #2051 — a compiler limitation, refused at its place: a `match` with a literal sub-pattern whose value is an
## aggregate, here a `str`, bound to a local instead of being returned. It gave a wrong length on x86_64.
## expect: reject "whose value is a `str`, a struct or another aggregate" "at line 7"
size := fn(o : Option(u64)) -> u64 {
  s := match o {
    None => "none"
    Some(1) => "one"
    _ => "other"
  }
  s.len
}
main := fn() -> u64 { size(Option(u64).None) }
