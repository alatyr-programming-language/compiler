## #1992: `compiles(…)` and `resolves(…)` as a `comptime if` condition in the shared IR (Comptime §6.1). The
## operand is inspected and never evaluated; the branch not selected is not resolved.
P := struct { x : u64, y : u64 }
sum := fn(p : P) -> u64 { p.x + p.y }
inc := fn(x : u64) -> u64 { x + 1 }
name := fn(s : str) -> usize { s.len }
stop := fn() -> u64 { panic("a query operand ran") }
one := fn() -> u64 {
  mut r : u64 = 0
  comptime if compiles(1) { r = r + 1 } else { return no_such_name() }
  comptime if compiles(inc(3)) { r = r + 2 }
  comptime if compiles(inc(stop())) { r = r + 4 }
  comptime if compiles(sum(P(x = 4, y = 2))) { r = r + 8 }
  comptime if not compiles(no_such_name()) { r = r + 16 }
  comptime if resolves(inc(1)) and not resolves(no_such_name(1)) { r = r + 32 }
  r
}
two := fn() -> u64 {
  mut r : u64 = 0
  for i in 0..2 {
    comptime if resolves(inc, 1) { r = r + 1 } else { r = r + 100 }
    comptime if resolves(inc, 1, 2) { r = r + 100 } else { r = r + 2 }
    comptime if resolves(no_such_name, 1) { r = r + 100 } else { r = r + 4 }
  }
  comptime if compiles(name(1)) { r = r + 100 } else { r = r + 8 }
  comptime if compiles(sum(1)) { r = r + 100 } else { r = r + 16 }
  r
}
main := fn() -> u64 {
  if one() != 63 { return 1 }
  if two() != 38 { return 2 }
  42
}
## expect: run 42
