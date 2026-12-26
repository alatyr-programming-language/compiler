- On aarch64, riscv64 and wasm, a function with a float traps where a block's local or a `for` variable
  hides a local that is read again or has another type (Declarations §6.1). The inner one wrote over the
  outer one, a wrong value (#2297).
