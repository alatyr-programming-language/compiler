## #2055 / Memory §4.5, MEM-17, with #1719 (fail closed): a program declaration of `str_at` taking
## `p : ptr(u8)` provably accepts a byte view's `s.ptr` and the byte offset `unchecked (s.ptr + k)`, since
## the sum has `p`'s type. This is how `lib/base/str.al` reads when it is checked on its own. Before the
## fix both calls were refused as a type mismatch: `s.ptr` spells its `u8` without text, and the sum had
## no spelling at all.
str_at := fn(p : ptr(u8), n : usize) -> str {
  sl := Slice(u8)(ptr = p, len = n)
  unchecked bitcast(str, sl)
}
tail := fn(s : str, k : usize) -> str { str_at(unchecked (s.ptr + k), s.len - k) }
head := fn(s : str, n : usize) -> str { str_at(s.ptr, n) }
main := fn() -> u64 {
  t := tail("xxhello", 2)
  h := head("hello", 1)
  tb := bytes(t)
  hb := bytes(h)
  if tb[0] != 104 or hb[0] != 104 { return 1 }
  u64(t.len) * 8 + u64(h.len) + 1
}
## expect: run 42
