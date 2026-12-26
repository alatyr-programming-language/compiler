## #2315: `expect` on an `Err` whose success type is a struct still ends the program (Stdlib §4).
## expect: run 1
E1 := enum { Bad }
H1 := struct { idx : usize }
one := fn(n : usize) -> Result(H1, E1) {
  if n == 0 { return Result(H1, E1).Err(E1.Bad) }
  Result(H1, E1).Ok(H1(idx = n))
}
main := fn() -> u8 {
  a := one(0).expect("one: refused")
  if a.idx == 0 { return 42 }
  43
}
