- On x86_64 a generic call that leaves its type argument out gives its struct result; it was read as zero
  (`g(w).v` with `g := fn(T : type, w : T) -> T`, #2557).
