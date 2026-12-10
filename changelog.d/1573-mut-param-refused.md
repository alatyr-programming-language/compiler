- A parameter written with `mut` (`fn(mut ys : [u64])`, `fn(in mut y : u64)`) is now refused at the
  parameter with a located diagnostic: a direction is `in`, `out` or `in out` (Functions §2.1). The
  compiler used to crash with SIGILL on some spellings and to report an unrelated unclosed group or
  missing body on others. PATCH.
