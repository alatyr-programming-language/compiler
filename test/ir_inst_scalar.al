## #1994 (docs/ir.md §7.2 slice 6): a generic instance whose type arguments are built-in scalars and
## whose signature, once they are substituted, is a scalar one is BUILT by the shared IR and selected on
## x86_64 under its legacy instance label (`emit_generic_label`), so legacy and IR-built callers reach
## the same definition. Each body reads its types from sema's records for that instance (option A).
##   * `same(u8)` / `same(i16)`: the result is re-canonicalized at the argument's width and signedness;
##   * `add(u32)` / `add(i64)`: arithmetic of the instance's own type;
##   * `pick(u8, i32)`: two type arguments, both erased from the value arguments;
##   * `twice(u16)`: its body spells `T` (`add(T, v, v)`), so slice 1 leaves it legacy; the
##     `add(u16)` it calls is IR-built, reached from a legacy caller.
## A swapped or mis-extended value answers its own code; 42 when all hold.
same := fn(T : type, v : T) -> T { v }
add := fn(T : type, a : T, b : T) -> T { a + b }
pick := fn(A : type, B : type, c : bool, a : A, b : B) -> B {
  if c { return b }
  b - b
}
twice := fn(T : type, v : T) -> T { add(T, v, v) }
main := fn() -> u64 {
  w : u8 = same(u8, 250)
  if w != 250 { return 1 }
  n : i16 = same(i16, -30000)
  if n > 0 { return 2 }
  if n != -30000 { return 3 }
  s : u32 = add(u32, 4000000000, 200000000)
  if s != 4200000000 { return 4 }
  t : i64 = add(i64, -5, 2)
  if t != -3 { return 5 }
  p : i32 = pick(u8, i32, true, 7, -9)
  if p != -9 { return 6 }
  if pick(u8, i32, false, 7, -9) != 0 { return 7 }
  d : u16 = twice(u16, 21)
  u64(d)
}
## expect: run 42
