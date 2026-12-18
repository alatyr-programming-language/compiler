## Comptime §1.1 (CT-16, spec#91 decided). Here the negative operand sits in a NESTED bitwise step:
## the inner `(0 - 1) & 255` is 255 on the unbounded two's complement, and the outer `| 0` keeps it,
## so the program returns 55 (#2058). At pin 1.9.0 this was open, and the fixture pinned that the IR
## builder's bitwise fold (#1611) checked every step of the tree, not only the top one, and built it
## as written, where `0 - 1` trapped at `u8` on every path.
## Its sibling: issue1611_neg_operand_bits_top.
main := fn() -> u64 {
  a : u8 = ((0 - 1) & 255) | 0
  u64(a) - 200
}
## expect: run 55
