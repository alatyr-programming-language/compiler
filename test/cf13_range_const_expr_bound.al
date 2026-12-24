## A constant-expression bound is evaluated over exact integers and only its result is checked against
## the other bound's type (Comptime §1.1, CT-14; Control Flow §6, CF-13): `1 - 2 + 3` is 2 at `usize`,
## although `1 - 2` alone is no `usize`. `negative_step` is checked and not called: the legacy x86
## emitter computes the expression at run time and traps on `1 - 2` (#1800). `main` runs a bound with no
## negative step.
negative_step := fn(n : usize) -> u64 {
  mut s : u64 = 0
  for i in (1 - 2 + 3)..n { s = s + 1 }
  s
}
main := fn() -> u64 {
  n : usize = 5
  mut s : u64 = 0
  for i in (3 - 2 + 1)..n { s = s + 1 }
  s + 39
}
## expect: run 42
