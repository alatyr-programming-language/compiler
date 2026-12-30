- On aarch64, riscv64 and wasm, a function with a float traps where a block's local or a `for` variable
  would share the place of the local or parameter it hides and give a wrong value (Declarations §6.1). It
  is built where the hidden one is not read again or is written first (#2297).
