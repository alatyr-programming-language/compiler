## Issue #716 — a `match` over `deref` of a pointer to an enum local of the same function. The legacy x86_64
## lowering cannot see the scrutinee's enum type and refuses it; the shared IR reads the pointee (#1992).
## aarch64, riscv64 and wasm still trap.
C := enum { R, G, B }
main := fn() -> u64 {
  mut x := C.G
  match deref(ptr(mut x)) { R => { return 10 }; G => { return 42 }; B => { return 30 } }
  return 1
}
## expect(x86_64): run 42
