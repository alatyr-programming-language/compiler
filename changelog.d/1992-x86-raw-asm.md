- **x86_64: raw machine instructions and `@abi(naked)` functions are emitted from the shared IR (#1992),** as one
  `raw` op for each instruction. A function whose instructions stand apart from one another, or in a loop, and one
  with `jmp` or with the address of a function beside its instructions, stay with the older emitter.
