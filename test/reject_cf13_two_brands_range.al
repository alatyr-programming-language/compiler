## Two different brands have no common type, though both brand `u64` (Types §5.4), so the range is
## ill-formed (Control Flow §6, CF-13).
## Parent `89cf5a14` (x86_64, omen): accepted, ran to 3.
Id := brand(u64)
Row := brand(u64)
main := fn() -> u64 {
  lo := Id(0)
  hi := Row(3)
  mut s : u64 = 0
  for i in lo..hi { s = s + 1 }
  s
}
## expect: reject "brand conversion" "at line 10"
