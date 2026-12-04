## Issue #1762 / Declarations §5, §6.1 — the `u64` local `pick` shadows the module function `pick`, so
## `pick(41)` calls a value that is not callable. The parent called the module function (answered 42).
pick := fn(x : u64) -> u64 { x + 1 }
main := fn() -> u64 {
  pick : u64 = 5
  pick(41)
}
## expect: reject "type mismatch at line 6"
