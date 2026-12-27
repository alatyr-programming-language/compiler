## Epic #1992 — `panic` as the right operand of `and` and as the condition of a `while`: it aborts there
## (Stdlib appendix §1.1), and where it is not evaluated the operator and the loop go on. `check_ir_took` pins
## the two functions to the shared IR.
##
## Parent 75cd941c (x86_64): the build stops with `internal: IR verify V7` in each of them.
## expect: run 42
both := fn(k : u64) -> u64 {
  if k > 3 and panic("both") { return 1 }
  k
}
either := fn(k : u64) -> u64 {
  if k > 3 or panic("either") { return k }
  1
}
turns := fn(k : u64) -> u64 {
  while panic("turns") { either(k) }
  k
}
main := fn() -> u64 {
  if both(2) != 2 or either(9) != 9 { return 1 }
  if both(1) == 9 { return turns(1) }
  42
}
