- **A store through a view whose value moves the index lands at the index read first** (#1992, Types §6.4):
  with `s := a[0..4]`, `s[i] = bump(i)` stored at the changed `i` on x86_64, aarch64 and riscv64.
- **A block's `s := t` of a view no longer replaces the outer `s`** (#1992): on all four backends reads after
  the block saw the inner view. Copying and re-pointing a view local are built in the shared IR.
