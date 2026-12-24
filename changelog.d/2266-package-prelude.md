- **A package reaches the base prelude's names by itself** (#2266, #642, #535, #1244, Stdlib §1). `Option`,
  `u128`, `uint(N)`, `Slice(T)`, `Arena`, `arena_over` and `AllocError` were unbound in a package that never
  spelled `Result`, and so was every prelude name written only in `package.al`. `assert`, `min`, `max`,
  `clamp` and the conversion `char(n)` were missing from any program that spelled no other prelude name;
  `char(n)` and `bitsN(x)` beside a function value stopped at the linker. Other bare base functions (`sort`,
  `starts_with`, `eq`) still need their path or another prelude name in the program. A private function
  named by its path as a value (`f := base::slice::sift_down`) is now refused by visibility (Modules §3), as
  a call of it is; it passed `check` and failed at the linker.
- **A bare name is the program's own before the library's** (#1775, #2266, Modules §3, §5). In a program
  that loads the prelude, a submodule's call of the root's own `max(a, b)` or `sort(a, b)` named the
  library's generic function and stopped inside the compiler, and a user module named like a library module
  (`char`, `cmp`, `slice`, `option`) ran the library's function instead of its own or its parent's, with a
  wrong value. A type the root declares (`Arena`) is found from such a module too.
- **A program may declare its own `Option`, `Result` or `AllocError` beside the prelude's.** The rest of the
  prelude did not check without its own `Option` (`invalid at line 42 in base__result`), a library function
  that returns the library's `Option` was read with the program's variants, and a `match` over the root's
  own `AllocError` was compared with the library's.
