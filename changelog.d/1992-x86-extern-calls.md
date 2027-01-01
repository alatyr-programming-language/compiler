- **x86_64: calls of `@extern` functions are emitted from the shared IR (#1992),** with structs, floats, `str`,
  stack arguments and variadics, and so are `@abi(c)` definitions with float parameters and results. A
  signature with an `f32` stays with the older emitter. The `bool` a C function returns is now read from its low
  byte, the only part the C convention defines; before, bits above it could turn `false` into `true`.
- **x86_64: an `f64` inside a nested struct, an array field or a generic instance crosses `@abi(c)` in the
  register C uses (#1992).** Such a struct, at most 16 bytes and passed or returned by value, was refused
  without a source line or put the `f64` in an integer register. One whose words C classes differently (an `f32`
  field where C is on the other side, a view, an array of 2- or 4-byte elements) is refused with its source line,
  and so is a signature that joins such a struct with a part this compiler does not place as C does yet: an `f32`,
  an `Option`, a slice, a tuple.
- **x86_64: a narrow integer and a brand or an alias of `f64` cross `@abi(c)` whole (#1992).** The bits C leaves
  undefined above a narrow result or parameter no longer reach the program, so a negative `i32` a C function
  returns is negative. An argument or a result of such a brand or alias, exchanged with a C function, travels in
  the register C uses for the `f64`.
