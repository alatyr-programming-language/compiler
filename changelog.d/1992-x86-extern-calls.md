- **x86_64: calls of `@extern` functions are emitted from the shared IR (#1992),** with structs, floats, `str`,
  stack arguments and variadics, and so are `@abi(c)` definitions with float parameters and results. A
  signature with an `f32` stays with the older emitter. The `bool` a C function returns is now read from its low
  byte, the only part the C convention defines; before, bits above it could turn `false` into `true`.
- **x86_64: an `f64` inside a nested struct, an array field or a generic instance crosses `@abi(c)` in the
  register C uses (#1992).** Such a struct, at most 16 bytes and passed or returned by value, was refused
  without a source line or put the `f64` in an integer register. One whose words C classes differently (an `f32`
  field, a view, an array of narrow elements) is now refused with its source line.
