- **A deferred action no longer changes the result of its function on x86_64** (#2360, Memory §5.8). A
  struct, enum, tuple, `Option` or `Result` of three to seven words is returned in registers that the deferred
  call overwrote, so the caller read wrong values.
