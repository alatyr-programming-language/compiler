## Issue #1762 — scope cases that must stay accepted (reviews of #2007): char literals `'{'`/`'"'` and
## `#` comments in a closed block, a `for` variable of the same name, a lambda parameter and a lambda-body
## local of the same name (they carry name offset 0, and the module function `pick` starts at offset 0,
## so a check by offset alone takes them for a top-level binding). Accept-only: running this shape segfaults on the parent too (#2008's class).
pick := fn(x : u64) -> u64 { x + 1 }
main := fn() -> u64 {
  mut c : u64 = 1
  if c == 1 {
    pick : u64 = 5
    k : char = '{'
    q : char = '"'
    # open { and don't say "hi
    c = pick - 4
  }
  for pick in 0..2 { w := pick }
  h := fn(pick : u64) -> u64 { pick + 1 }
  j := fn(y : u64) -> u64 {
    pick : u64 = 1
    y + pick
  }
  pick(38) + c + h(0) + j(0)
}
## expect: accept
