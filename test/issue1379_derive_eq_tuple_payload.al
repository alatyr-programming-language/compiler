## #1379 / Comptime §5.5 (CT-9): derived `eq` compares a two-field payload componentwise, so two equal
## `EN.B(3, -9)` values are equal. x86_64 once instantiated `eq` at the pattern name `P` instead of the
## payload type and answered 10.
EN := enum { A(u64), B(u8, i64), C }
main := fn() -> u64 {
  if not eq(EN, EN.B(3, 0 - 9), EN.B(3, 0 - 9)) { return 10 }
  42
}
## expect(x86_64): run 42
