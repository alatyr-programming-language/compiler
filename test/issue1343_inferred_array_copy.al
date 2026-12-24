## #1343: `ys := xs` over a fixed-array local infers the array type (Declarations §3.2), so `ys[i]`
## indexes the copy (Types §4.5): integer elements, enum elements, and a copy that stays separate from
## its source. The literal is annotated because a bare one defaults to `isize` (TYP-16), which
## `-> u64` does not accept.
C := enum { R, G, B }

ints := fn() -> u64 {
  xs : [u64; 2] = [7, 42]
  ys := xs
  ys[1]
}

enums := fn() -> u64 {
  xs : [C; 2] = [C.B, C.G]
  ys := xs
  match ys[0] { R => { return 1 }; G => { return 2 }; B => { return 42 } }
  3
}

separate := fn() -> u64 {
  mut xs : [u64; 2] = [7, 42]
  ys := xs
  xs[1] = 5
  ys[1]
}

main := fn() -> u64 {
  if ints() != 42 { return 11 }
  if enums() != 42 { return 12 }
  if separate() != 42 { return 13 }
  42
}
## expect: run 42
