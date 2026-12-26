- On x86_64 `hash(s)` with a `str` and no type argument compiles beside the derived operations; it was refused
  as "omits its comptime type argument" (#2516, Functions §2.4). The `HashMap` operations are built by the
  shared IR.
