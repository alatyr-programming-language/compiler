## Issue #2027 / Declarations §5, §6.1 — a local shadows the module function of its name, so `pick` here is
## an `f64` local and holds a value that is not callable. `check` accepted the call.
pick := fn(x : u64) -> u64 { x + 1 }
main := fn() -> u64 {
  pick : f64 = 5.0
  pick(41)
}
## expect: reject "type mismatch" "at line 6"
