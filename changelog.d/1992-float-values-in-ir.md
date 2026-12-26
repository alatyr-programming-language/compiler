- **`f32` and `f64` arithmetic on x86_64 follows Concurrency §7 inside a function (#1992).** A function whose
  floats are locals, literals and the results of `+ - * /`, `-x` and comparisons is built by the shared
  IR. An `f32` operation now rounds at `f32` (`16777216.0 + 1.0` is `16777216.0`; it was computed as an
  `f64`), `-x` of `0.0` is `-0.0` (it was `+0.0`), and a floating-point literal, a hexadecimal one
  included, is converted from its text once, to the nearest value of its own type.
- **A floating-point operation the x86-legacy emitter cannot do is refused, at its line (#1992).** In a function
  the shared IR does not build yet, `+ - * /`, a comparison or a conversion over an element or a field reached
  through another place (`a.r[2] - a.r[1] > a.r[0]`, `u64(p.xs[i])`) was computed on the bits as integers, or
  stopped as an internal error. The message says to bind the operand to a local first.
