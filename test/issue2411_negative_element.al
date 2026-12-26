## #2411 — a literal expression that is an element of an array or a component of a tuple, or is stored into one,
## takes that element's type (Types §2.3, Declarations §3.4), and with no context the native signed integer
## (Types §9.1). A negative one is an `i64` subtraction, which borrows nothing.
## `arr` and `pair` are unannotated literals, `ann` an annotated tuple, `mixed` one whose components differ, so a
## context taken from the first component would be wrong; `store` writes elements and components; `nested` reads the
## components of a tuple whose first one is itself a tuple or a comparison, each by its own type.
##
## Parent e2e1f620 (x86_64): every function but `main` trapped, exit 132.
## expect: run 42
arr := fn() -> i64 {
  xs := [3, 5, 2 - 9]
  xs[0] + xs[2]
}
pair := fn() -> i64 {
  t := (10, 4 - 6)
  t.0 + t.1
}
ann := fn() -> i64 {
  t : (u8, i64) = (1, 2 - 9)
  t.1
}
mixed := fn() -> u8 {
  t := (u8(200), 4 - 6)
  t.0
}
store := fn() -> i64 {
  mut xs := [10, 20]
  xs[1] = 0 - 7
  mut t : (i64, u8) = (1, 2)
  t.0 = 0 - 5
  xs[0] + xs[1] + t.0
}
nested := fn() -> i64 {
  mut t := ((1, 3 - 10), 4 - 6)
  t.0.1 %= 4
  b := (1 < 2, 3 - 8)
  if not b.0 { return 0 }
  t.0.1 + t.1 + b.1
}
main := fn() -> u64 {
  if arr() != 0 - 4 { return 1 }
  if pair() != 8 { return 2 }
  if ann() != 0 - 7 { return 3 }
  if mixed() != 200 { return 4 }
  if store() != 0 - 2 { return 5 }
  if nested() != 0 - 10 { return 6 }
  42
}
