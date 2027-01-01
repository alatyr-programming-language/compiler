- **x86_64: calls of `@extern` functions are emitted from the shared IR (#1992),** with structs, floats, `str`,
  stack arguments and variadics, and so are `@abi(c)` definitions with float parameters and results. A
  signature with an `f32` stays with the older emitter. The `bool` a C function returns is now read from its low
  byte, the only part the C convention defines; before, bits above it could turn `false` into `true`.
- **x86_64: a struct crosses `@abi(c)` by value in the registers C uses whenever its bytes are C's (#1992).** That
  holds for an `f64` in a nested struct, an array field or a generic instance, and for narrow fields that share
  an eightbyte; such a struct was refused without a source line or put the `f64` in an integer register. An
  `f32` field crosses when the struct keeps it in four bytes, as in `{ f32 }` and `{ f32, usize }`.
- **x86_64: a struct kept otherwise than C lays it out is refused where C may be on the other side (#1992),** with
  its source line: an `f32` beside an `i64`, `u64` or `f64`, where this compiler keeps it as an `f64`, and an array
  of 2- or 4-byte elements. Between two functions of the program such a struct crosses as before. Beside a struct
  with a nested, array or generic field, a part this compiler does not place as C does yet is refused too: an
  `f32`, an `Option`, a slice, a tuple, a struct with a brand or an alias of a narrow type.
- **x86_64: a narrow integer and a brand or an alias of `f64` cross `@abi(c)` whole (#1992).** The bits C leaves
  undefined above a narrow result or parameter no longer reach the program, so a negative `i32` a C function
  returns is negative. An argument or a result of such a brand or alias, exchanged with a C function, travels in
  the register C uses for the `f64`.
