## #2286 (Stdlib §5.1): `allocate` takes bytes. `std::time` asked for 2 and wrote a 16-byte timespec, so a
## clock read over an 8-byte arena overwrote what follows the buffer. The request now does not fit, and the
## read answers its documented zero timespec; over 16 bytes it fits.
main := fn() -> u64 {
  mut words : [u64; 4] = [0, 0, 7, 7]
  buf := unchecked bitcast(ptr(mut bits8), ptr(mut words))
  mut small := arena_over(buf, 8)
  a := std::time::now_realtime(ptr(mut small))
  if a.sec != 0 or a.nsec != 0 or words[1] != 0 { return 1 }
  mut whole := arena_over(buf, 16)
  b := std::time::now_realtime(ptr(mut whole))
  if b.sec == 0 or words[2] != 7 or words[3] != 7 { return 2 }
  42
}
## expect: run 42
