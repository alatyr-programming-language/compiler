## #2240: the built-in `str_eq(a, b)` compares two `str` by content (Stdlib appendix §3.6), and
## `panic(msg)` of a runtime `str` (§1.1) is built in a function whose other paths return.
at := fn(h : Option(u64), msg : str) -> u64 {
  match h { Some(x) => { x }; None => { panic(msg) } }
}
kw := fn(s : str, w : str) -> bool { str_eq(s, w) }
either := fn(s : str) -> bool { str_eq(s, "ptr") or str_eq(s, "deref") }
pick := fn(n : u64) -> str { if n == 0 { return "deref" }; "derex" }
cnt := fn(s : str) -> u64 { mut r : u64 = 0; if not str_eq(s, "") { r = 1 }; r }
main := fn() -> u64 {
  if at(Option(u64).Some(7), "no value") != 7 { return 1 }
  if not kw("abc", "abc") { return 2 }
  if kw("abc", "abd") or kw("abc", "ab") or kw("", "a") { return 3 }
  if not kw("", "") { return 4 }
  if not either(pick(0)) or either(pick(1)) or not either("ptr") { return 5 }
  if cnt("") != 0 or cnt("x") != 1 { return 6 }
  42
}
## expect: run 42
