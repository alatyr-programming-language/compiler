## Issue #1572 — the same array type, spelled with `_` / a leading zero / a named length, still binds.
K := 3
main := fn() -> u64 {
  xs : [u64; 3] = [40, 1, 1]
  ys : [u64; 0_3] = xs
  zs : [u64; K] = ys
  zs[0] + zs[1] + zs[2] - 0
}
## expect: run 42
