## Issue #2027 / Declarations §5, §6.1 — a local shadows the module function of its name, so `pick` here is
## a local of a value `loop` and holds a value that is not callable. `check` accepted the call.
pick := fn(x : u64) -> u64 { x + 1 }
main := fn() -> u64 {
  r := loop {
    pick : u64 = 5
    break pick(41)
  }
  r
}
## expect: reject "type mismatch" "at line 7"
