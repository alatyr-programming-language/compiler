## A constant-expression bound is evaluated over exact integers and only its result is checked against
## the other bound's type (Comptime §1.1, CT-14; Control Flow §6, CF-13): `1 - 2 + 3` is 2 at `usize`,
## although `1 - 2` alone is no `usize`.
main := fn() -> u64 {
  n : usize = 5
  mut s : u64 = 0
  for i in (1 - 2 + 3)..n { s = s + 1 }
  s + 39
}
## expect: run 42
