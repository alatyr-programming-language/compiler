## Issue #2027 / Declarations §5, §6.1 — a local shadows the module function of its name, so `pick` here is
## a parameter, in a function whose body is one expression and holds a value that is not callable. `check` accepted the call.
pick := fn(x : u64) -> u64 { x + 1 }
g := fn(pick : u64) -> u64 { pick(41) }
main := fn() -> u64 { g(1) }
## expect: reject "type mismatch" "at line 4"
