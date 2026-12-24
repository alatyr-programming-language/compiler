- On x86_64 a local declared from a struct `if` expression with a parameter as one branch,
  `mut q := if c { p } else { Pt(x = 1, y = 1) }`, now holds a copy of the value (Memory §5.9); the program
  ended with a segmentation fault before (#2289). PATCH.
