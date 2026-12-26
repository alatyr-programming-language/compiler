- On x86_64 a generic that takes a `Slice(T)` reads its elements when `T` is a struct: `s[i]` read the wrong
  place (#2532, Types §7).
