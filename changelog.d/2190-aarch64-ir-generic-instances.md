- **`alatyr aarch64-ir` emits generic instances (#2190).** A program that called a generic function was
  refused at the call. The instance is built and named as x86_64 does; one the shared IR does not build is
  a located line that names it.
