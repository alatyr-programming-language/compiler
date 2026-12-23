- **`alatyr aarch64-ir` takes the address of a view's data, an array element and a struct field (#2215).**
  `v.ptr` of a `Slice(T)`, `ptr(xs[i])` (with the bound check of `xs[i]`) and `ptr(s.f)` were refused.
