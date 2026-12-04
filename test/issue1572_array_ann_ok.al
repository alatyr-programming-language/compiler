## Issue #1572 — the same array type with its length spelled another way (`0_3`, a named length `K`)
## still binds: the new fence compares literal lengths by value and leaves a named length alone.
## Accept-only: the value of such a copy is #1834's (a named or respelled length miscopies on x86_64).
K := 3
main := fn() -> u64 {
  xs : [u64; 3] = [40, 1, 1]
  ys : [u64; 0_3] = xs
  zs : [u64; K] = ys
  zs[0]
}
## expect: accept
