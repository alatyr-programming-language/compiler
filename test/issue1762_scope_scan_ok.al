## Issue #1762 — the scope judgement must not refuse these (review of #2007): a char literal `'{'` or
## `'"'` inside the closed block, a lambda parameter of the same name, a local inside a lambda body.
## Accept-only: running this shape segfaults on the parent too (#2008's class).
pick := fn(x : u64) -> u64 { x + 1 }
main := fn() -> u64 {
  mut c : u64 = 1
  if c == 1 {
    pick : u64 = 5
    k : char = '{'
    q : char = '"'
    c = pick - 4
  }
  h := fn(pick : u64) -> u64 { pick + 1 }
  j := fn(y : u64) -> u64 {
    pick : u64 = 1
    y + pick
  }
  pick(38) + c + h(0) + j(0)
}
## expect: accept
