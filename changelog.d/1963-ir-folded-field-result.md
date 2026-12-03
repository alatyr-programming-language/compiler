- The shared IR builds functions that return, or call a function returning, a struct with a
  niche-folded `Option(ptr(T))` field, as one pointer word (#1963; Types §6.2, Memory §4.2). aarch64,
  riscv64 and wasm keep such functions on their legacy emitters (#1724). PATCH.
