- **A range slice of a view, or with bounds known only at run time, is built by the shared IR (#2359).** On
  x86_64 `v[lo..hi]` with `hi` above the length, or `lo` above `hi`, answered a view of memory outside `v`;
  it now traps. aarch64, riscv64 and wasm trapped on every such slice; one of word-sized elements now works.
