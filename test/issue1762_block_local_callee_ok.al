## Issue #1762 — once a shadowing block-local's block has closed, the module function is callable again
## (Declarations §6.1).
pick := fn(x : u64) -> u64 { x + 1 }
main := fn() -> u64 {
  mut c : u64 = 1
  if c == 1 {
    pick : u64 = 5
    c = pick
  }
  pick(36) + c
}
## expect: run 42
