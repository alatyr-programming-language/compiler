## Issue #1762 / Declarations §6.1 — a PARAMETER named like a module function shadows it in the whole
## body, also inside a nested block: `pick(41)` calls a `u64`. The parent called the module function.
pick := fn(x : u64) -> u64 { x + 1 }
f := fn(pick : u64) -> u64 {
  if pick > 0 {
    return pick(41)
  }
  0
}
main := fn() -> u64 { f(1) }
## expect: reject "type mismatch at line 6"
