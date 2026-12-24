## expect: reject "type mismatch" "at line 7"
## #1657, Declarations §3.1: an `Option(u64)` does not initialize an `Option(u8)`.

mk := fn() -> Option(u64) { return Option(u64).Some(300) }
main := fn() -> u8 {
  a := 1
  o : Option(u8) = mk()
  match o {
    Some(f) => { return f }
    None => { return u8(a) }
  }
}
