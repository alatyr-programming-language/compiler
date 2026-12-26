## #1992 — `==` over two constructor operands whose payload holds an enum one level down compares by variant
## and payload (Stdlib appendix §2.6). #511 is wasm's answer to it: the nested enum is compared by address.
A := enum { X(u64), Y(i32) }
N := struct { a : u64, e : A }
Q := enum { M(N), K }
main := fn() -> u64 {
  x := N(a = 1, e = A.X(5))
  y := N(a = 1, e = A.X(5))
  z := N(a = 1, e = A.X(6))
  if Q.M(x) == Q.M(z) { return 1 }
  if Q.M(x) == Q.K { return 2 }
  if not (Q.M(x) == Q.M(y)) { return 3 }
  if Q.M(x) != Q.M(y) { return 4 }
  42
}
## expect: run 42
