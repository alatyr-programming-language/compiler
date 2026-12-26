- **An alias of another module's function may have a built-in's name** (#2285, Declarations §6.1). With
  `shl := m::add`, the call `shl(40, 2)` ran the built-in shift and answered 160; it calls `m::add` now, on
  every backend, also for a nested module's function (`shl := m::i::f`). The same holds for `size`, `align`, `len`,
  `str_eq`, `byte_at`, `panic`, `bitcast` and the others, and for a function a nested module declares under such a name.
  A function declared under such a name is meant only in its own module and the modules under it: `shl(10, 2)` in `main`
  no longer runs the `shl` that an unrelated module `m` declares.
  This is so for a method call too: `v.shl(1)` is `shl(v, 1)`. Call `m::shl(v, 1)`, or bind `shl := m::shl`.
  `shl`, `shr`, `rotl` and `rotr` of a struct, an enum, a `str`, an array or a float are refused, where they shifted
  the value's first word.
  The standard library's own calls keep the built-in. A call the aliased function does not accept is refused, as beside a
  declared function (#1719). An alias of a function of the same module (`shl := f`), of a re-export or in `package.al` is not linked yet,
  as under any other name (#2156); it fails the build instead of answering the built-in's value.
