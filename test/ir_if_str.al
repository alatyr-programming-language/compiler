## #2289: an `if` expression whose value is a `str` (Control Flow §4, Types §7): a result, one branch of
## it a parameter (`word`), and a declaration (`wlen`). `guard` is an `if` with no value whose other branch
## diverges.
mut N : u64 = 0
guard := fn(ok : bool) { if ok { N = N + 1 } else { panic("ir_if_str: no") } }
word := fn(c : bool, s : str) -> str { if c { s } else { "none" } }
wlen := fn(c : bool) -> u64 {
  w := if c { "abcdef" } else { "xy" }
  u64(w.len)
}
main := fn() -> u64 {
  guard(true)
  if N != 1 { return 3 }
  if word(true, "hey") != "hey" or word(false, "hey") != "none" { return 1 }
  if wlen(true) != 6 or wlen(false) != 2 { return 2 }
  42
}
## expect: run 42
