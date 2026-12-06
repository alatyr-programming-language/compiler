## #1998 follow-up: a value `if` whose one branch is a `panic` call (divergent: it never yields the
## branch's value), as the body of a match arm. The IR builder built the live branch, then returned on
## the divergent one before closing the `if` region, so its `else`/`end` was never emitted: the next
## `else` of the enclosing match chain, or the function's end, left the verifier an unbalanced region
## (rule V7) and the build failed with an internal error. Found in the compiler's own
## `lower::emit_byte_array_return_value` once #2016 let the builder reach it. The shapes: a divergent
## `else` and a divergent `then` in an arm followed by another arm, the same in a void tail match, and
## a plain statement `if` (`seq`, already built correctly) as a control.
mut hits : u64 = 0
bump := fn() -> u64 {
  hits = hits + 1
  hits
}
seq := fn(v : u64) -> u64 {
  if v == 1 { bump() } else { panic("seq: v is not 1") }
  bump()
  hits
}
arm := fn(k : u64, v : u64) -> u64 {
  match k {
    0 => { if v == 1 { bump() } else { panic("arm: v is not 1") } }
    1 => { if v != 1 { panic("arm: v is not 1") } else { bump() } }
    _ => { panic("arm: k out of range") }
  }
  hits
}
tally := fn(k : u64) {
  match k {
    0 => { if hits == 4 { bump() } else { panic("tally: hits is not 4") } }
    _ => { bump() }
  }
}
main := fn() -> u64 {
  if seq(1) != 2 { return 1 }
  if arm(0, 1) != 3 { return 2 }
  if arm(1, 1) != 4 { return 3 }
  tally(0)
  tally(7)
  if hits != 6 { return 4 }
  42
}
## expect: run 42
