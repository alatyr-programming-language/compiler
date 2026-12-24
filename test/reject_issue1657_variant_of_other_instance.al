## expect: reject "type mismatch" "at line 5"
## #1657, Declarations §3.1: a variant taken from `Option(u64)` is an `Option(u64)`.

main := fn() -> u8 {
  o : Option(u8) = Option(u64).Some(41)
  match o {
    Some(v) => { return v }
    None => { return 1 }
  }
}
