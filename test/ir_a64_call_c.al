## #2208 — calls of `@extern` declarations in the shared IR (`call_c`, ABI appendix §4.4): narrow signed and
## unsigned arguments and results, a `bool`, a pointer, eight arguments, no result, and one symbol imported
## under two names. The definitions are this program's own `@export`s. `aarch64-ir` refused every such call.
@export("cc_low") def_low := fn(a : i8, b : u8, c : i16, d : u16) -> i32 { i32(a) + i32(b) + i32(c) + i32(d) }
@export("cc_neg") def_neg := fn(a : i32) -> i32 { 0 - a }
@export("cc_odd") def_odd := fn(a : u32) -> bool { a % 2 == 1 }
@export("cc_put") def_put := fn(p : ptr(mut u64), v : u32) { deref(p) = u64(v) }
@export("cc_sum") def_sum := fn(a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, h : u64) -> u64 {
  a + 2 * b + 3 * c + 4 * d + 5 * e + 6 * f + 7 * g + 8 * h
}

low := @extern("cc_low") fn(a : i8, b : u8, c : i16, d : u16) -> i32
neg := @extern("cc_neg") fn(a : i32) -> i32
minus := @extern("cc_neg") fn(a : i32) -> i32
odd := @extern("cc_odd") fn(a : u32) -> bool
cc_put := @extern fn(p : ptr(mut u64), v : u32)
sum := @extern("cc_sum") fn(a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, h : u64) -> u64

main := fn() -> u64 {
  if low(-100, 200, -30000, 60000) != 30100 { return 1 }
  if neg(7) != -7 { return 2 }
  if minus(neg(7)) != 7 { return 3 }
  if not odd(4294967295) { return 4 }
  if odd(4294967294) { return 5 }
  mut v : u64 = 1
  cc_put(ptr(mut v), 4000000000)
  if v != 4000000000 { return 6 }
  if sum(1, 2, 3, 4, 5, 6, 7, 8) != 204 { return 7 }
  42
}
## expect(x86_64): run 42
## expect(aarch64): run 42
## expect(riscv64): run 42
