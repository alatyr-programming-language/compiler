## Issue #2285 / Type System §3.2 (OP-6) — an array is not an operand of the prelude's `rotl`: the lowering
## rotated its first element.
main := fn() -> u64 {
  xs : [u64; 2] = [42, 1]
  rotl(xs, 1)
}
## expect: reject "type mismatch" "at line 5"
