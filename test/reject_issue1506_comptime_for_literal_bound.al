## #1506: a range whose bounds are both bare literals has no type context, so each bound takes the default
## type, the native signed integer (Types §9.1), and a literal outside its range is a compile error. The
## bound below is 2^63 + 1. It used to be carried as a negative pattern: the loop unrolled zero times and
## the program answered 7 on all four backends, with nothing reported.
main := fn() -> u64 {
  mut a : u64 = 0
  comptime for i in 0 .. 9223372036854775809 { a = a + 1 }
  return a + 7
}
## expect: reject "type mismatch at line 7 in "
