## Issue #1528 — Grammar §3.7 (SYN-8): a `,` is not an arm separator. An expression arm; it was accepted.
E := enum { A, B }
f := fn(e : E) -> u64 {
  match e {
    A => 3,
    B => 4
  }
}
main := fn() -> u64 { f(E.A) }
## expect: reject "NOT AN ARM SEPARATOR" "at line 5"
