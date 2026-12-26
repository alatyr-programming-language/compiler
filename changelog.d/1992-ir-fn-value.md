- **On x86_64 a local bound to a function calls that function** (#1992, Functions §1.5), also when an inner
  block binds the same name to another one or a module function has that name. The inner binding used to
  replace the outer one, a silent wrong value, and still does on aarch64, riscv64 and wasm.
