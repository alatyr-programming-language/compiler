## #2293: a store of a literal sema records no type for is built at the type of its place (Types §6.5):
##   * a negative literal into a field through a pointer (`fld`), a narrow local (`nar`), an array global
##     (`cell`) and a scalar global (`glob`);
##   * the literal address of the empty view `str_at(0, 0)` (Stdlib appendix §3.6) (`none`).
R := struct { a : i64, b : i64 }
mut TBL : [i64; 4] = [0; 4]
mut BASE : i64 = 0

fld := fn(p : ptr(mut R)) { deref(p).a = -1 }
nar := fn(c : bool) -> i64 {
  mut w : i32 = 6
  mut b : i8 = 7
  if c { w = -70000 ; b = -128 }
  i64(w) + i64(b)
}
cell := fn(i : usize) { TBL[i] = -7 }
glob := fn() { BASE = -8 }
none := fn(c : bool) -> str {
  if c { return "some" }
  str_at(0, 0)
}

main := fn() -> u64 {
  mut r := R(a = 5, b = 6)
  fld(ptr(mut r))
  if r.a != 0 - 1 or r.b != 6 { return 1 }
  if nar(true) != 0 - 70128 or nar(false) != 13 { return 2 }
  cell(2)
  if TBL[1] != 0 or TBL[2] != 0 - 7 or TBL[3] != 0 { return 3 }
  glob()
  if BASE != 0 - 8 { return 4 }
  y := none(true)
  n := none(false)
  if y.len != 4 or n.len != 0 { return 5 }
  42
}
## expect: run 42
