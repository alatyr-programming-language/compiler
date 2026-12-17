## A range whose two bounds have no common type — a `usize` lower bound and an `i32` upper bound, one
## unsigned and one signed — is ill-formed (Control Flow §6, CF-13). The range operator's two operands
## are integers of opposite signedness, and a signed<->unsigned conversion is always explicit
## (Types §4.3, only widening is implicit), so `check` refuses it with a located diagnostic.
main := fn(lo : usize, hi : i32) -> u64 {
  mut s : u64 = 0
  for i in lo..hi { s = s + 1 }
  s
}
## expect: reject "integers of opposite signedness"
