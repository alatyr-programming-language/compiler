## #1573 — the same ill-formed parameter after a direction (`in mut`), on a scalar. Due a located
## refusal on its line. On the parent `check` refused it with "a `fn` SIGNATURE must be followed by a
## braced BODY", a message about a construct the program does not contain.

g := fn(in mut y : u64) -> u64 {
  y
}

main := fn() -> u64 {
  g(42)
}
## expect: reject "a parameter takes no" "at line 5"
