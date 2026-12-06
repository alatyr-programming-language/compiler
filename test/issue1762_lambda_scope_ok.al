## Issue #1762 — lambda cases that must stay accepted (reviews of #2007): a lambda parameter and a
## lambda-body local named like the module function `pick`, and calls `h(0)` / `j(0)` through locals that
## hold lambdas (a function value is one scalar word to the type records, so a check by kind alone takes
## it for a value).
pick := fn(x : u64) -> u64 { x + 1 }
main := fn() -> u64 {
  h := fn(pick : u64) -> u64 { pick + 1 }
  j := fn(y : u64) -> u64 {
    pick : u64 = 1
    y + pick
  }
  pick(38) + h(0) + j(1)
}
## expect: run 42
