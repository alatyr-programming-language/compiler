## #710 / Types §8: `@offset(0)` makes `lo` share `hi`'s bytes, so writing `lo` last leaves 42 in both,
## and `tail` follows at byte 4. aarch64, riscv64 and wasm once dropped the offset and read `hi` from its
## own slot (7, exit 1).
Reg := @packed struct { hi : u32, @offset(0) lo : u32, tail : u8 }
main := fn() -> u64 {
  r := Reg(hi = 7, lo = 42, tail = 9)
  if u64(r.hi) != 42 { return 1 }
  if u64(r.lo) != 42 { return 2 }
  if u64(r.tail) != 9 { return 3 }
  42
}
## expect: run 42
