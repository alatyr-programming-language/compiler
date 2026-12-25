@export("cv_sum") def_sum := fn(n : i64, a : i64, b : i64, c : i64) -> i64 { n * 1000 + a * 100 + b * 10 + c }
@export("cv_open") def_open := fn(path : ptr(u8), flags : i32, mode : u32) -> i32 {
  if unchecked bitcast(usize, path) == 0 { return -1 }
  flags + i32(mode)
}
@export("cv_none") def_none := fn(a : u64) -> u64 { a + 1 }

sum := @extern("cv_sum") @abi(c) fn(n : i64, args : ...) -> i64
c_open := @extern("cv_open") @abi(c) fn(path : ptr(u8), flags : i32, args : ...) -> i32
none := @extern("cv_none") @abi(c) fn(a : u64, args : ...) -> u64

pub main := fn() -> u64 {
  small : i8 = -2
  yes := true
  if unchecked sum(3, 1, small, i64(4)) != 3084 { return 1 }
  if unchecked sum(0, yes, 2, 3) != 123 { return 2 }
  p := bytes("/tmp")
  mode : u32 = 420
  if unchecked c_open(p.ptr, 577, mode) != 997 { return 3 }
  if unchecked none(4) != 5 { return 4 }
  42
}
## expect(x86_64): run 42
## expect(aarch64): run 42
## expect(riscv64): run 42
