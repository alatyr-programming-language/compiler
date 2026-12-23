pub main := fn() -> u64 {
  n := std::io::print("Hello, std!\n")
  std::io::print_int(0 - 12345)
  std::io::print("\n")
  e := std::io::write_fd(99, bytes("x"))
  if n < 0 or e > 0 { return 1 }
  u64(n) + u64(0 - e) + 21
}
