## #1992 (Stdlib appendix §2.6): `==` and `!=` of two whole elements of a fixed-array parameter whose struct
## holds a `str` compare the string by content: equal bytes at two addresses are equal, and a different
## field, byte or length is not. Bits 1, 2, 4 and 8 of the answer are the four pairs.
## expect(x86_64): run 15
P := struct { x : u64, s : str }
eq2 := fn(ps : [P; 2]) -> u64 {
  if ps[0] == ps[1] { return 1 }
  return 0
}
ne2 := fn(ps : [P; 2]) -> u64 {
  if ps[0] != ps[1] { return 1 }
  return 0
}
main := fn() -> u64 {
  t := "zab"
  u := str_at((t.ptr + 1), 2)
  a : [P; 2] = [P(x = 1, s = "ab"), P(x = 1, s = u)]
  b : [P; 2] = [P(x = 1, s = "ab"), P(x = 1, s = "ac")]
  c : [P; 2] = [P(x = 1, s = "ab"), P(x = 2, s = "ab")]
  d : [P; 2] = [P(x = 1, s = "ab"), P(x = 1, s = "abc")]
  r := eq2(a) * 1 + ne2(b) * 2 + ne2(c) * 4 + ne2(d) * 8
  w := ne2(a) * 1 + eq2(b) * 2 + eq2(c) * 4 + eq2(d) * 8
  if w != 0 { return 100 + w }
  r
}
