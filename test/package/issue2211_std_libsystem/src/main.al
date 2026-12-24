pub main := fn() -> u64 {
  n := std::io::print("Hello, std!\n")
  std::io::print_int(12345)
  std::io::print("\n")
  x := bytes("x")
  e := std::io::write_fd(99, x)
  if n < 0 or e > 0 { panic("std::io did not answer") }
  u64(n) + u64(0 - e) + 21
}
## expect: run 42
