## Issue #2027 / Declarations §5, §6.1 — a local shadows the module function of its name, so `pick` here is
## the variable of a `for` and holds a value that is not callable. `check` accepted the call.
pick := fn(x : u64) -> u64 { x + 1 }
main := fn() -> u64 {
  mut c : u64 = 0
  for pick in 0..2 { c += pick(1) }
  c
}
## expect: reject "type mismatch" "at line 6"
