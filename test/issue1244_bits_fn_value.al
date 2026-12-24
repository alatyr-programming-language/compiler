## Issue #1244 — `bitsN(x)` beside a function value: the parent emitted a call of `<module>__bits8` and
## stopped at the linker. Types §2 and §4.2: `bitsN(x)` converts the value to N bits. Every width, a literal
## and a run-time operand; each wrong step returns its own code.
eq8 := fn(b : bits8) -> bool { u8(b) == 98 }
eq16 := fn(b : bits16) -> bool { u16(b) == 9800 }
eq32 := fn(b : bits32) -> bool { u32(b) == 980000 }
eq64 := fn(b : bits64) -> bool { u64(b) == 98 }
main := fn() -> u64 {
  mut n : u64 = 97
  n = n + 1
  f8 := eq8
  f16 := eq16
  f32v := eq32
  f64v := eq64
  if not f8(bits8(98)) { return 1 }
  if not f8(bits8(n)) { return 2 }
  if not f16(bits16(n * 100)) { return 3 }
  if not f32v(bits32(n * 10000)) { return 4 }
  if not f64v(bits64(n)) { return 5 }
  42
}
## expect: run 42
