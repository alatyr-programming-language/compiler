## #1992 (Comptime §3.1): a function whose `comptime if` reads a build or target fact or a module constant is
## built in the shared IR, with only the selected branch. The branch not taken is not built, and `and` / `or`
## are decided by the operand that settles them.
WIDE : u64 = 9
ON : bool = true

fact := fn() -> u64 {
  mut r : u64 = 0
  comptime if target.os == Os.freebsd { r += 100 } else { r += 2 }
  r
}
konst := fn() -> u64 {
  mut r : u64 = 0
  comptime if ON and WIDE > 8 { r += 1 } else { r += 100 }
  comptime if not ON { r += 100 } else { r += 2 }
  comptime if WIDE <= 8 { r += 100 }
  r
}
## Inside a loop, with a local declared in the branch.
loops := fn() -> u64 {
  mut r : u64 = 0
  for i in 0..3 {
    comptime if ON { k : u64 = i * 2 ; r += k } else { r = 100 }
  }
  r
}

main := fn() -> u64 {
  if fact() != 2 { return 1 }
  if konst() != 3 { return 2 }
  if loops() != 6 { return 5 }
  42
}
## expect: run 42
