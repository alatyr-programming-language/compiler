## Issue #2027 / Declarations §5, §6.1 — the call stands inside an operator, in the value a nested `if`
## carries out of the loop. `pick` is the loop body's local there, not the module function.
pick := fn(x : u64) -> u64 { x + 1 }
main := fn() -> u64 {
  r := loop {
    pick : u64 = 5
    if pick == 5 { break pick(40) + 1 }
  }
  r
}
## expect: reject "type mismatch" "at line 7"
