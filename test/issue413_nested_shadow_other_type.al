## #413 / Declarations §6.1: a nested-block declaration of a DIFFERENT type shadows the enclosing `r`
## only inside its block, so the `match` sees the outer `Some(9)` and answers 100 + 9 = 109. Every
## backend once bound the inner `r` to the outer local's storage, so `Ok(7)` wrote discriminant 0 into
## it and the `None` arm answered 50.
pick := fn(flag : bool) -> usize {
  r := Option(usize).Some(9)
  if flag { r := Result(usize, u32).Ok(7) }
  mut out : usize = 77
  match r {
    Some(v) => { out = 100 + v }
    None => { out = 50 }
  }
  return out
}

main := fn() -> u64 { return u64(pick(true)) }
## expect: run 109
