## Two bounds of one signedness that differ only in width have a common type (the wider one), so the
## range is well-formed (Control Flow §6, CF-13): a `u16` lower bound and a `u32` upper bound.
main := fn() -> u64 {
  lo : u16 = 2
  hi : u32 = 44
  mut s : u64 = 0
  for i in lo..hi { s = s + 1 }
  s
}
## expect: run 42
