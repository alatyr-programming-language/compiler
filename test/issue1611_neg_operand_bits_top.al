## Comptime §1.1 (CT-16, spec#91 decided): in an integer constant expression `&`, `|` and `^` act on
## the unbounded two's complement, whatever the context type, so `(0 - 1) & 255` is 255 at `u8` and
## the program returns 55 (#2058). At pin 1.9.0 this was open, and the fixture pinned that the IR
## builder's literal-only bitwise fold (#1611) did not choose a value: the expression was built as
## written and `0 - 1` trapped at `u8` on every path.
## Its sibling: issue1611_neg_operand_bits_nested.
main := fn() -> u64 {
  a : u8 = (0 - 1) & 255
  u64(a) - 200
}
## expect: run 55
