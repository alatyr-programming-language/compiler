- **A negative value written with literals works as an array element and as a tuple component** (#2411,
  Types §2.3, §9.1, Declarations §3.4). `xs := [3, 5, 2 - 9]`, `t := (4, 0 - 6)`, an annotated tuple
  `t : (u8, i64) = (1, 2 - 9)`, and a store `xs[1] = 0 - 7` or `t.0 = 0 - 5` trapped, because the
  subtraction was checked as an unsigned one. A constant
  expression whose result fits the type and whose step does not (`200 + 100 - 258` as a `u8`, `3 - 8 + 47` as a
  `u64`) is its value: it no longer traps as a struct's field or a function's result in a function with a float
  local (Comptime §1.1).
