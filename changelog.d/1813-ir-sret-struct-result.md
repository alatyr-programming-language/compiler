- The shared IR builds functions that return, or call a function returning, a struct wider than eight
  words, and x86_64 selects them with its legacy hidden result pointer convention for a struct of eight
  words or more, so IR-built and legacy functions call each other either way (#1813). aarch64, riscv64
  and wasm keep such functions on their legacy emitters. PATCH.
