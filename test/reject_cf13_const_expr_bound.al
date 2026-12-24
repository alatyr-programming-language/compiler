## A constant-expression bound is checked by its result against the other bound's type: `0 - 1` is -1,
## which no `usize` holds (Control Flow §6, CF-13; Comptime §1.1, CT-14).
## Parent `89cf5a14` (x86_64, omen): accepted, trapped at run time.
main := fn() -> u64 {
  n : usize = 3
  mut s : u64 = 0
  for i in (0 - 1)..n { s = s + 1 }
  s
}
## expect: reject "type mismatch" "at line 7"
