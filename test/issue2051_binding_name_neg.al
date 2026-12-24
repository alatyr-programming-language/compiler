## #2051 — a compiler limitation, refused at its place: beside a literal sub-pattern, the arms of one
## variant share one name per payload component.
## expect: reject "must bind a payload component under one name" "at line 9"
main := fn() -> u64 {
  o : Option(u64) = Some(2)
  match o {
    Some(1) => 1
    Some(v) => v
    Some(w) => w + 1
    None => 2
  }
}
