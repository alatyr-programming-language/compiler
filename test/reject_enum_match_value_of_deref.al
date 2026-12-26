## Issue #716 — the same enum read through `v := deref(ptr(mut x))` into a value local first. The legacy x86_64
## lowering refuses it; the shared IR copies the pointee (#1992). aarch64, riscv64 and wasm still trap.
C := enum { R, G, B }
main := fn() -> u64 {
  mut x := C.B
  v := deref(ptr(mut x))
  match v { R => { return 10 }; G => { return 20 }; B => { return 42 } }
  return 1
}
## expect(x86_64): run 42
