- The allocator of `alloc::with` reaches an allocating call in a struct, enum or array literal, an index, a
  field base, a `deref`, a `loop` value, and the value of every form of assignment. Those calls were
  refused, or failed at link (#1846, #1401, #1240).
