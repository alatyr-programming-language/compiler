## A library function whose parameter spells its view `[T]` takes it as one spelled `Slice(T)` (Types §7,
## Stdlib appendix §3.5, #1992): `std::io::write_fd` takes `[u8]`, and `std::io::print` passes it one.
main := fn() -> i64 {
  mut a : [u8; 4] = [111, 107, 33, 10]
  n := std::io::write_fd(1, a[0..4])
  if n != 4 { return 1 }
  m := std::io::print("two\n")
  if m != 4 { return 2 }
  42
}
## expect: run 42
