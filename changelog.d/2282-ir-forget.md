- **The shared IR builds the built-in `forget(x)` (#2282).** It discharges the obligation to consume `x`
  and runs nothing (Memory §5.9). A function that called it trapped on aarch64, riscv64 and wasm.
