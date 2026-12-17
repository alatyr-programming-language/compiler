## Two bounds of one signedness that differ only in width have a common type (the wider one), so the
## range is well-formed (Control Flow §6, CF-13): a `u16` lower bound and a `u32` upper bound.
main := fn(lo : u16, hi : u32) -> u64 {
  mut s : u64 = 0
  for i in lo..hi { s = s + 1 }
  s
}
