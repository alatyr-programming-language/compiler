## Issue #2027 / Declarations §5, §6.1 — a local shadows the module function of its name, so `pick` here is
## a parameter of a lambda and holds a value that is not callable. `check` accepted the call.
pick := fn(x : u64) -> u64 { x + 1 }
ap := fn(g : fn(u64) -> u64) -> u64 { g(3) }
main := fn() -> u64 {
  ap(fn(pick : u64) -> u64 { pick(1) })
}
## expect: reject "type mismatch" "at line 6"
