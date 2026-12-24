## Proposal #2 / scalar-IR fold-3: unchecked native logical shifts with immediate value/count fold
## around the implicit `%rcx` count move. 17 << 1 + 17 >> 1 = 34 + 8 = 42. `c` folds into bit 63 (#2262),
## and 2^63 / 2^62 - 2 = 0 adds nothing to the result.
main := fn() -> u64 {
  a : u64 = unchecked shl(17, 1)
  b : u64 = unchecked shr(17, 1)
  c : u64 = unchecked shl(1, 63)
  a + b + (c / 4611686018427387904 - 2)
}
## expect(x86_64): run 42
