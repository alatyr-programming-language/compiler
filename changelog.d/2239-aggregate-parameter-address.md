- `ptr(p)` of a struct parameter is the address of the caller's place for `out` and `in out`, and of the
  callee's own value for `in`, on aarch64, riscv64 and wasm too: `test/ir_param_addr.al` answered 1 on the
  first two and trapped on wasm (#2239; Functions §2.1, §4.1). PATCH.
