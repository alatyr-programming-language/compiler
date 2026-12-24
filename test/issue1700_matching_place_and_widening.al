## expect: run 42
## #1700 control: a place of the parameter's own type binds `in out` and `out`; a by-value argument still
## widens (Types §4.3); a name bound twice at two types is judged by neither binding alone. `usize` and
## `isize` name `u64` and `i64` here (Types §7), so each binds the other's parameter, for a local, a field
## and an element. The rule is `check`'s, so `judged` only has to be accepted and built: what a field place
## and a name after its shadow's block evaluate to is held by `issue1696_field_place_arg` and
## `issue1867_if_block_shadow`.

add := fn(in out x : u64, by : u64) { x = x + by }
bump := fn(in out x : usize) { x = x + 1 }
set := fn(out x : u32) { x = 7 }
neg := fn(out x : i64) { x = -3 }
S := struct { n : usize }
judged := fn(b : u32) -> u8 {
  mut a : u64 = 20
  add(a, b)
  if a > 0 {
    a : u32 = 5
    if a != 5 { return 1 }
  }
  mut s := S(n = 20)
  add(s.n, 2)
  u8(a + s.n)
}
main := fn() -> u8 {
  mut a : u64 = 20
  mut b : u32 = 0
  set(b)
  add(a, b)
  if a != 27 { return judged(b) }
  mut z : usize = 1
  add(z, 1)
  if z != 2 { return 2 }
  mut q : [u64; 2] = [1, 18]
  bump(q[1])
  if q[1] != 19 { return 4 }
  mut i : isize = 0
  neg(i)
  if i != -3 { return 5 }
  add(a, 15)
  u8(a)
}
