## expect: reject "type mismatch" "at line 9"
## #1657, Declarations §3.1: `Option(F)` and `Option(B)` are two types (Types §4.1), and only widening is
## implicit, so the result of `mk` does not initialize `o`.

B := brand(u64)
F := brand(u64)
mk := fn() -> Option(B) { return Option(B).Some(B(41)) }
main := fn() -> u8 {
  o : Option(F) = mk()
  match o {
    Some(f) => { return u8(u64(f)) }
    None => { return 1 }
  }
}
