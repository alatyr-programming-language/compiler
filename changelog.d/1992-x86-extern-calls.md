- **x86_64: calls of `@extern` functions are emitted from the shared IR (#1992),** with structs, floats, `str`,
  stack arguments and variadics, and so are `@abi(c)` definitions with float parameters and results. A
  signature with an `f32` stays with the older emitter. The `bool` a C function returns is now read from its low
  byte, the only part the C convention defines; before, bits above it could turn `false` into `true`.
