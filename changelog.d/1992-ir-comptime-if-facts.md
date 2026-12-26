- **On x86_64 a `comptime if` may compare `size(T)` and `align(T)`** (#1992, Comptime §3.1) in a function the
  shared IR builds; the condition was refused. aarch64, riscv64 and wasm still trap there.
