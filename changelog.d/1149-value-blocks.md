- A branch of a value `match` or `if`, and a block in value position, may hold several statements or leave the
  function or the loop: `None => { z := 1 ; z }`, `3 => { continue }`. A bare arm may stand beside a braced one.
  Before, the statements after the construct were swallowed or misread (#1149, #1141).
- A block that ends without a value, and a value `if` without an `else`, are refused where a value is needed
  (#1149).
  Not covered yet, as before: a `match` at the end of a function with a braced first arm and another arm that leaves the
  function, and a branch of several statements beside one that ends in `panic(…)` (#2494). Both are refused.
