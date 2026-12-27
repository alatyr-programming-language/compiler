- **A module-level value starts at its initializer's value, or the initializer is refused (#2579).** On x86_64
  `mut a := u64(5)` started at zero with no diagnostic, and so did every other `mut` initializer that was not
  a literal or `+ - * / %` over literals and constants: a conversion, a comparison, an `if`, a shift,
  `size(T)`, a constant's field. Converted elements of an array were zero on every target. A quotient above
  the `i64` range was wrong too (#2470), and the other targets trapped on `K := 0 - 5` and on the least `i32`
  (#590, #1285), or read a constant struct's float field as 0 on wasm (#591). One evaluator now answers for
  all four: literals, constants, operators, conversions, brand constructors, `if`, `size`, `align`, `bitcast`,
  and a field, an element or the length of a constant, each at its own type. On x86_64 `ptr(X)` and a
  function's name are stored too; the other targets still trap where such a value is read. An initializer with
  no compile-time value, such as a call of a function, declared or not, or the value of a `mut`, is a located
  error of `check`; assign it in a function instead.
