- **On x86_64 a `comptime if` over a `match` takes the branch its selected arm names** (#1994, #2367,
  Comptime §8.2). With `false` in the first arm (`match typeinfo(T) { Struct(_) => false; _ => true }`) the
  other branch was built. This holds for the functions the shared IR builds; aarch64, riscv64 and wasm
  still take the wrong branch.
