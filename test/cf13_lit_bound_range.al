## A literal bound takes the other bound's type (Control Flow §6, CF-13), so `0..n` with `n : usize` is
## well-formed — the literal is no integer of its own and clashes with nothing.
main := fn() -> u64 {
  n : usize = 42
  mut s : u64 = 0
  for i in 0..n { s = s + 1 }
  s
}
## expect: run 42
