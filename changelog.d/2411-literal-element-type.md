- **A negative value written with literals works as an array element and as a tuple component** (#2411,
  Types §2.3, §9.1, Declarations §3.4). `xs := [3, 5, 2 - 9]`, `t := (4, 0 - 6)`, an annotated tuple
  `t : (u8, i64) = (1, 2 - 9)`, and a store `xs[1] = 0 - 7` or `t.0 = 0 - 5` trapped, because the
  subtraction was checked as an unsigned one.
