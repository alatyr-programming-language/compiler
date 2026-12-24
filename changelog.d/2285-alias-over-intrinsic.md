- **An alias of another module's function may have a built-in's name** (#2285, Declarations §6.1). With
  `shl := m::add`, the call `shl(40, 2)` ran the built-in shift and answered 160; it calls `m::add` now, on
  every backend. The same holds for `size`, `align`, `len`, `str_eq`, `byte_at`, `panic`, `bitcast` and the others.
  An alias of a function of the same module (`shl := f`) is not linked yet, as under any other name (#2156);
  it fails the build instead of answering the built-in's value.
