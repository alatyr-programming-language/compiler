## A literal bound takes the other bound's type and is checked against it, so `-1..n` with `n : usize`
## is a compile error (Control Flow §6, CF-13; Types §9.1).
## Parent `89cf5a14` (x86_64, omen): accepted, ran to 0.
main := fn() -> u64 {
  n : usize = 3
  mut s : u64 = 0
  for i in -1..n { s = s + 1 }
  s
}
## expect: reject "type mismatch" "at line 7"
