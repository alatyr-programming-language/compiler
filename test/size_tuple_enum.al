## #1813: the size of a tuple with an enum component counts the enum. Before #1813
## `tuple_type_size_bytes` read every enum as 0 bytes, so `size((E, u8))` answered 8 while `size(E)`
## answered 8 too. Types §6.1: the components are laid out in order, each at the next multiple of its
## alignment, and the size is rounded up to the tuple's alignment, so a tuple is never smaller than the
## sum of its components. That relation holds for every enum layout the spec allows. On the parent: 1;
## on #1813: 42.
E := enum {
  A,
  B,
  C,
}

main := fn() -> u64 {
  t := size((E, u8))
  e := size(E)
  u := size(u8)
  if t >= e + u { 42 } else { 1 }
}
## expect: run 42
