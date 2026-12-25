- **`alatyr aarch64-ir` calls C variadics (#2210).** An `@extern @abi(c)` function with `args : ...` takes
  integer, `bool` and pointer arguments, at most eight in total: in registers on Linux, the rest on the stack
  on macOS. A function that called one was refused.
