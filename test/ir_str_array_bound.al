## Epic #1992 — an index past the end of a fixed array of `str` traps (Types §6.4).
## expect: trap
pick := fn(i : usize) -> str { names := ["a", "b"]; names[i] }
main := fn() -> i32 {
  s := pick(2)
  i32(s.len)
}
