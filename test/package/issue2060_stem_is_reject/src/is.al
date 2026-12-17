## Issue #2060 — a module file whose stem is the contextual keyword `is`. Compiled alone it is a
## manifest-less root and runs; inside the package it is refused (MOD-18).
main := fn() -> u64 {
  return 6
}
## expect: run 6
