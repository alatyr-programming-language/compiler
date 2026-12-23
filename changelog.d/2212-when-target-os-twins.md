- **A `when target.os` guard holds on every backend (#2212).** `aarch64`, `riscv64`, `wat` and `ir` kept both
  alternatives of a declaration guarded by the operating system; they folded only `target.arch`.
