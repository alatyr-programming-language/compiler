## Epic #1992 — a parameter or local named like a prelude namespace (`target`, `verify`) shadows it
## (Declarations §6.1): `target.len` is a field of the parameter, checked and typed as one.
## expect: run 42
P := struct { n : usize, s : usize }
width := fn(target : str) -> usize { target.len }
first := fn(target : str) -> u8 { bytes(target)[0] }
total := fn(verify : P) -> usize { verify.n + verify.s }
local := fn(k : usize) -> usize {
  target := P(n = k, s = 2)
  target.n * target.s
}
main := fn() -> i32 {
  if width("abcd") != 4 or first("a") != 97 { return 1 }
  if total(P(n = 5, s = 6)) != 11 or local(8) != 16 { return 2 }
  42
}
