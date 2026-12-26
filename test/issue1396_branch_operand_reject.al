## #1396 — an `if` operand of `==` whose value is a multi-word enum the comparison routing does not
## classify (its first branch is a local, not a constructor or a call). By Stdlib appendix §2.6 the
## comparison is true. The legacy x86_64 lowering cannot route it to the structural `eq` and stops at the
## `if`'s source line; the shared IR compares the two values (#1992).

E := enum { U, A(u64), T(u8, u64) }

main := fn() -> u64 {
  c := true
  x := E.T(4, 5)
  w := E.U
  if not ((if c { x } else { w }) == E.T(4, 5)) { return 11 }
  42
}
## expect: run 42
