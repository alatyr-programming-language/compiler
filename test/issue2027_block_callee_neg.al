## Issue #2027 / Declarations §5, §6.1 — a local shadows the module function of its name, so `pick` here is
## a `u64` local bound in the same block and holds a value that is not callable. `check` accepted the call.
pick := fn(x : u64) -> u64 { x + 1 }
main := fn() -> u64 {
  mut c : u64 = 1
  if c == 1 {
    pick : u64 = 5
    c = pick(41)
  }
  c
}
## expect: reject "type mismatch" "at line 8"
