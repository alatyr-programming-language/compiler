## expect: reject "type mismatch" "at line 9"
## #1657, Declarations §3.1: every type argument counts, here the error type of a `Result` held by a
## local.

E1 := enum { X, Y }
E2 := enum { P, Q }
main := fn() -> u8 {
  r : Result(u64, E1) = Result(u64, E1).Ok(41)
  s : Result(u64, E2) = r
  match s {
    Ok(v) => { return u8(v) }
    Err(e) => { return 1 }
  }
}
