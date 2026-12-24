## expect: run 42
## A trailing comment stays on the first line of the construct fmt expands (Tooling §4.3.4, TOOL-26,
## #1554), and does not keep that construct on one line. One that fits stays on its line.
E := enum { A, B }
a_function_with_a_long_name := fn(a : u64) -> u64 { a }
f := fn(e : E) -> u64 {
  y : u64 = match e { A => 1; B => 2 }  # fits
  z := match e { A => a_function_with_a_long_name(1111111111); B => a_function_with_a_long_name(2222222222) }  # wide
  w := match e {
    A => 1; B => 2  # two arms on a line
    # above no arm
  }
  v := if y == 1 { a_function_with_a_long_name(1111111111111111) } else { a_function_with_a_long_name(2222) }   # cond
  if z == 1111111111 and w == 1 and v == 1111111111111111 { return y + 41 }
  0
}
main := fn() -> u64 { f(E.A) }
