- **aarch64 and riscv64: an enum or struct that is the payload of another enum keeps all its words**
  (#2217, Overview §6). Returned from a function, copied, or passed as an argument, `Result(u64, E).Err(e)`
  carried only the first word of `e`, so a `match` on it bound the discriminant (13 for 42).
