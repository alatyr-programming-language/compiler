## `<`, `<=`, `>` and `>=` over `str` compare the contents (Stdlib appendix §2.6): the first differing byte
## decides, as an unsigned byte, and a proper prefix is the smaller. Each operand is evaluated once, left first.
lt := fn(a : str, b : str) -> bool { a < b }
le := fn(a : str, b : str) -> bool { a <= b }
gt := fn(a : str, b : str) -> bool { a > b }
ge := fn(a : str, b : str) -> bool { a >= b }
## the four answers as one number: lt le gt ge
all := fn(a : str, b : str) -> u64 {
  mut r : u64 = 0
  if lt(a, b) { r = r + 1000 }
  if le(a, b) { r = r + 100 }
  if gt(a, b) { r = r + 10 }
  if ge(a, b) { r = r + 1 }
  r
}
ident := fn(c : str) -> bool { (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or (c >= "0" and c <= "9") or c == "_" }
Log := struct { n : u64 }
pick := fn(l : ptr(mut Log), k : u64, s : str) -> str { l.n = l.n * 10 + k; s }
## `defer` in scope, and an early return
once := fn(l : ptr(mut Log), s : str) -> bool {
  defer { l.n = l.n + 1 }
  r := pick(l, 1, s) < pick(l, 2, "mm")
  if r { z := "zz"; return z > s }
  false
}
main := fn() -> i64 {
  if all("a", "b") != 1100 { return 1 }
  if all("b", "a") != 11 { return 2 }
  if all("same", "same") != 101 { return 3 }
  if all("ab", "abc") != 1100 { return 4 }
  if all("abc", "ab") != 11 { return 5 }
  if all("", "a") != 1100 or all("", "") != 101 { return 6 }
  ## a byte at or above 128 is larger than every ASCII one
  if all("é", "z") != 11 or all("a~", "aé") != 1100 { return 7 }
  ## a word-wise comparison would let a later byte decide
  if all("b0000000", "a9999999") != 11 or all("aaaaaaaab", "aaaaaaaaa") != 11 { return 8 }
  if not ident("q") or not ident("Q") or not ident("7") or not ident("_") { return 9 }
  if ident("-") or ident("[") or ident("{") or ident("/") or ident(":") { return 10 }
  mut l := Log(n = 0)
  if not once(ptr(mut l), "aa") or l.n != 13 { return 11 }
  if once(ptr(mut l), "nn") or l.n != 1313 { return 12 }
  42
}
## expect: run 42
