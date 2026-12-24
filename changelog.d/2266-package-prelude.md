- **A package reaches the base prelude's names by itself** (#2266, #642, #535, #1244, Stdlib §1). `Option`,
  `u128`, `uint(N)`, `Slice(T)`, `Arena`, `arena_over` and `AllocError` were unbound in a package that never
  spelled `Result`. `assert`, `min`, `max`, `clamp` and the conversion `char(n)` were missing from any
  program that spelled no other prelude name; `char(n)` and `bitsN(x)` beside a function value stopped at
  the linker. Other bare base functions (`sort`, `starts_with`, `eq`) still need their path or another
  prelude name in the program. A private function named by its path as a value
  (`f := base::slice::sift_down`) is now refused by visibility (Modules §3), as a call of it is; it passed
  `check` and failed at the linker.
- **A user module named like a library module calls its own functions** (#1775, Modules §3, §5). In a program
  that loads `base::char`, a bare `to_upper` inside a user module `char` ran the library's function.
