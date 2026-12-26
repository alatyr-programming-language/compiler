## e2e — loop-as-expression break-value type-consistency GUARD (Control Flow §3, §7.2): a path that
## leaves the function instead of the loop (`return`) imposes NO constraint on the loop's value type —
## `break 40` + `return` in the same value-loop must stay accepted. A bare `break` is not such a path: it
## leaves the loop without the value (`reject_bare_break_*`).
main := fn() -> u64 {
  mut k : u64 = 0
  z := loop {
    if k == 0 {
      k = 1
      break 40
    }
    return 9
  }
  z - 40 + k                       ## 40 - 40 + 1 = 1; check only asserts acceptance
}
## expect: accept
