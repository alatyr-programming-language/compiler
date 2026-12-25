- On x86_64 `deref(f(x)).a = v` now evaluates `f(x)` before `v` (Memory §1.6, OP-13); the value ran first
  before. A function named only in such a place is now emitted; the link failed on it before (#2391). PATCH.
