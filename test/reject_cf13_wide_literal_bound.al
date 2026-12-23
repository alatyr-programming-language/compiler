## A literal bound not representable in the other bound's type is a compile error (Control Flow §6,
## CF-13; Types §9.1): 300 does not fit `u8`.
## Parent `89cf5a14` (x86_64, omen): accepted, ran to 0.
main := fn() -> u64 {
  n : u8 = 3
  mut s : u64 = 0
  for i in n..300 { s = s + 1 }
  s
}
## expect: reject "type mismatch" "at line 7"
