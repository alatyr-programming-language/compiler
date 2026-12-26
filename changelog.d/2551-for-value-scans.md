- **`for x in a` no longer crashes the compiler** beside an `@owning` value, after its discharge, in a
  `defer`, or under `@limits(no_unchecked)`: four scans of a function's statements read the upper bound
  that such a loop does not have (Control Flow §6, #2551).
