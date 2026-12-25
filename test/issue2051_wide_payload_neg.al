## #2051 — a compiler limitation, refused at its place: a literal sub-pattern in a variant with several payload
## components of which one, here the `str`, is wider than a machine word. The test read the wrong word: 3 for 2.
## expect: reject "in a variant with several payload components" "at line 8"
E := enum { Q(u64, str), B }
f := fn(e : E) -> u64 {
  match e {
    B => 4
    Q(1, "ab") => 2
    Q(_, _) => 3
  }
}
main := fn() -> u64 { f(E.Q(1, "ab")) }
