## Issue #1572 / Types §6.4 — `N` is part of `[T; N]`: a `[u64; 3]` local does not initialize a
## `[u64; 2]` binding. The parent accepted it (x86_64 40, wasm 42, aarch64/riscv64 trap).
main := fn() -> u64 {
  xs : [u64; 3] = [40, 1, 1]
  ys : [u64; 2] = xs
  ys[0] + 2
}
## expect: reject "type mismatch at line 5"
