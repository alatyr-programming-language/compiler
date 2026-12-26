- **Conversions between integers and floats are built by the shared IR on x86_64 (#1992).** An integer is
  rounded once at the target's own format, so a `u64` above 2^63 and an `f32` no longer pass through a second
  rounding, and a float out of the integer's range, or a NaN, traps in checked code.
