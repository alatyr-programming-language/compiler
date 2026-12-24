## #2051 / Control Flow §5.1 — literal sub-patterns alone do not cover a payload: refused, at the pattern.
## expect: reject "no arm is seen to take the REMAINING payloads" "at line 6"
main := fn() -> u64 {
  o : Option(u64) = Option(u64).Some(2)
  match o {
    Some(1) => { return 1 }
    None => { return 2 }
  }
}
