## expect: run 42
## #2193, Control Flow §7.2: the operand of `break` is an ordinary expression, so a function called only
## there is emitted, from the nearest loop and from a labeled one. Each was an undefined reference at link.

bump := fn(n : u64) -> u64 { n }
once := fn(n : u64) -> u64 { n + 1 }
main := fn() -> u64 {
  x : u64 = @label(outer) loop {
    loop { break outer (bump(28) + 4) }
    break 9
  }
  y : u64 = loop { break once(9) }
  x + y
}
