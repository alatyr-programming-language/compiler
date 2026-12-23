- **`std::io`, `std::os`, `std::time` and `std::fmt` reach macOS through `libSystem` (#2211).** ABI appendix §5
  gives macOS no system-call interface, so `alatyr aarch64-ir` refused every macOS program that printed,
  opened a file or mapped memory. Failures are `-errno` as on Linux. Linux behaviour is unchanged.
