- The legacy x86_64 emitter refuses `w = f(w)` with a located diagnostic when `f` returns a struct of
  eight words or more. It used to pass `w`'s address as both the hidden result pointer and the
  argument, so a callee that reads its argument after writing its result answered a wrong value. Bind
  the result to a new local first (`n := f(w)`, then `w = n`). The shared IR is not affected. The
  legacy aarch64 and riscv64 emitters still answer the overwritten value, recorded as known
  deviations (#2031). PATCH.
