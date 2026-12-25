- **A package accepts `size(T)`, `align(T)` and `typeinfo(T)` on the enclosing function's type parameter** (#2395,
  Comptime §3.2). `check` and `build` of a package refused every generic function that asked, while the same text as a
  single file passed. An undeclared name in that position is still refused.
