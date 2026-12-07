## #923 / Declarations §7: a module global's initializer `0 - 1` is a constant expression, so `S[0]` is
## -1. aarch64, riscv64 and wasm once laid the cell down as 0 (exit 0 where 42 is due).
mut S : [i64; 2] = [0 - 1, 7]
main := fn() -> u64 { if S[0] == 0 - 1 { return 42 } return u64(S[0] % 1000) }
## expect: run 42
