## #2051 / Control Flow §5.3 — an arm after the one that binds every payload of its variant can never run. It
## is refused where it stands; the rewrite of the literal arms used to drop it, with the error in its body.
## expect: reject "this `match` arm can never run" "at line 8"
main := fn() -> u64 {
  match Option(u64).Some(2) {
    Some(1) => 1
    Some(v) => v
    Some(2) => nosuch(3)
    None => 0
  }
}
