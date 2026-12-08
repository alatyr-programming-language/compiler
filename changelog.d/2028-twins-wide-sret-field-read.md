- A field read straight off a struct-valued call — `wide(k).j` as the value of a `return`, an `if`
  guard or an operand — runs on aarch64, riscv64 and wasm. When the struct is wider than the eight
  register-result words, the callee delivers it through the hidden result pointer (x8 on AArch64, a0 on
  LP64) or its `$__sp` block on wasm, and an anonymous result has no local to point any of them at: all
  three twins fell to their fail-loud field arm (aarch64 and riscv64 SIGTRAP 133, wasm `unreachable`
  134). Each now reserves a scratch block in its own aggregate region, hands its base down as the hidden
  result pointer for that one call, and loads the field's word back out of it; two sibling reads in one
  expression get two distinct blocks. A result whose layout the emitter cannot place stays a located trap.
  The shape was already answered at eight words or fewer, where the shared-IR selector takes the function.
  PATCH.
