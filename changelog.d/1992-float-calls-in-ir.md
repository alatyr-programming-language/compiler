- **A function with `f32` or `f64` parameters or a float result is built by the shared IR on x86_64 (#1992).**
  Its body then follows Concurrency §7: an `f32` parameter is an `f32`, and its arithmetic rounds at `f32`.
  Generic functions instantiated at `f32` or `f64` are built too.
