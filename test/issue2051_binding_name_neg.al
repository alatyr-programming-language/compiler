## #2051 — a compiler limitation, refused at its place: beside a literal sub-pattern, the arms of one
## variant share one name per payload component.
## expect: reject "must bind a payload component under one name" "at line 10"
E := enum { Two(u64, u64), None }
main := fn() -> u64 {
  o := E.Two(2, 4)
  match o {
    Two(1, _) => 1
    Two(v, 3) => v
    Two(w, _) => w + 1
    None => 2
  }
}
