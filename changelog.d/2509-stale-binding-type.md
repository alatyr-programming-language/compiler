- On aarch64, riscv64 and wasm a payload binding of a `match` in a package no longer takes the type of an
  unrelated name, which could make a comparison or a width wrong with no diagnostic (#2509).
