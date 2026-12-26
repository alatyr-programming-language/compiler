- **Codegen: `ptr(G)` of a module global is built by the shared IR** (#1995). An immutable scalar or
  struct global had no storage on x86_64, so `deref(ptr(g))` read a frame slot (#1706); it now has one
  read-only cell, and every `ptr(g)` in the program is that address. A function that takes a global's
  address no longer falls back to the legacy emitter, which also answered wrong values for the code around
  it (#1550, #1565, #1645, #1665, #1696, #1837).
