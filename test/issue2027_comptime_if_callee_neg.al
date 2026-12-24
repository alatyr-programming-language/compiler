## Issue #2027 / Declarations §5, §6.1 — a local shadows the module function of its name, so `pick` here is
## a local in the selected branch of a `comptime if` (Comptime §9.2) and holds a value that is not callable. `check` accepted the call.
pick := fn(x : u64) -> u64 { x + 1 }
main := fn() -> u64 {
  comptime if true {
    pick : u64 = 5
    return pick(1)
  }
  0
}
## expect: reject "type mismatch" "at line 7"
