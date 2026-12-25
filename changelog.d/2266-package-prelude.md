- **A package reaches the base prelude's names by itself** (#2266, #642, #535, #1244, Stdlib §1). `Option`,
  `u128`, `uint(N)(…)`, `Slice(T)`, `Arena`, `arena_over` and `AllocError` were unbound in a package that never
  spelled `Result`, and so was every prelude name written only in `package.al`. `assert`, `min`, `max`,
  `clamp` and the conversion `char(n)` were missing from any program that spelled no other prelude name;
  `char(n)` and `bitsN(x)` beside a function value stopped at the linker. Other bare base functions (`sort`,
  `starts_with`, `eq`) still need their path or another prelude name in the program. A private function
  named by its path as a value (`f := base::slice::sift_down`) is now refused by visibility (Modules §3), as
  a call of it is; it passed `check` and failed at the linker.
- **A word loads the prelude only where the program does not bind it** (#2266, Declarations §6.1). A local, a
  parameter, a pattern's binding, a field, an argument's name, a variant, a function, a type, a module, a
  binding or a listed projection of the name keeps its meaning, and the program is compiled as before. A
  package that binds one of these names in one module and wants the prelude's in another still has to use a
  second prelude word there (#2332). In a package without another prelude word, `uint(N)` as a type alone
  and `u128` as a field's type stay the machine word they were (#2390). `char(n)` loads its module only where
  the program binds no name of that module (`to_upper`, `is_digit`, …) and no `Option` of its own.
- **A bare name is the program's own before the library's, and a path names the module's own** (#1775, #2266,
  Modules §2, §3, §5). In a program that loads the prelude, a submodule's call of the root's own `max(a, b)`
  or `sort(a, b)` named the library's generic function and stopped inside the compiler, and a user module
  named like a library module (`char`, `cmp`, `slice`, `option`) ran the library's function instead of its
  own or its parent's, with a wrong value. A type the root declares (`Arena`) is found from such a module
  too. `zed::assert(…)` through `g := zed`, and an `Option` or `AllocError` of the program reached by a path,
  a binding or a listed projection, are the program's own.
- **A program may declare its own `Option`, `Result` or `AllocError` beside the prelude's.** The rest of the
  prelude did not check without its own `Option` (`invalid at line 42 in base__result`), a library function
  that returns the library's `Option` was read with the program's variants, and a `match` over the root's
  own `AllocError` was compared with the library's.
