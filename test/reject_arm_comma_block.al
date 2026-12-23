## Issue #1528 — Grammar §3.7 (SYN-8): a `,` is not an arm separator. A block arm of a statement `match`: the comma was
## refused, but as an unrelated error elsewhere (#1298).
E := enum { A, B }
f := fn(e : E) -> u64 {
  match e {
    A => { return 3 }
    B => { return 4 },
  }
  0
}
main := fn() -> u64 { f(E.A) }
## expect: reject "NOT AN ARM SEPARATOR" "at line 7"
