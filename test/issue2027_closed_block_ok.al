## Issue #2027 / Declarations §6.1 — a name bound in a block means the module function again once the block
## has ended: in the `else` of the `if` whose first branch binds it, after a `while` body that binds it,
## and after a `for` whose variable has it.
pick := fn(x : u64) -> u64 { x + 1 }
in_else := fn(n : u64) -> u64 {
  mut c := n
  if c == 1 {
    pick : u64 = 5
    c = pick
  } else {
    c = pick(c)
  }
  c
}
after_while := fn(n : u64) -> u64 {
  mut c := n
  while c < 3 {
    pick : u64 = 1
    c += pick
  }
  pick(c)
}
after_for := fn(n : u64) -> u64 {
  mut c := n
  for pick in 0..2 { c += u64(pick) }
  pick(c)
}
main := fn() -> u64 {
  if in_else(1) != 5 { return 1 }
  if in_else(2) != 3 { return 2 }
  if after_while(1) != 4 { return 3 }
  if after_for(1) != 3 { return 4 }
  42
}
## expect: run 42
