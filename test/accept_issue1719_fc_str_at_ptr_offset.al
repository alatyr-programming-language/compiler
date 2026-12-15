## #2055 / Memory §4.5, MEM-17, with #1719 (fail closed): a program declaration of `str_at` taking
## `p : ptr(u8)` provably accepts a byte view's `s.ptr` and the byte offset `unchecked (s.ptr + k)`, since
## the sum has `p`'s type. This is how `lib/base/str.al` reads when it is checked on its own. Before the
## fix both calls were refused as a type mismatch: `s.ptr` spells its `u8` without text, and the sum had
## no spelling at all. The declaration answers the bytes as a `Slice(u8)`, the pair a `str` view is.
str_at := fn(p : ptr(u8), n : usize) -> Slice(u8) { Slice(u8)(ptr = p, len = n) }
tail := fn(s : str, k : usize) -> Slice(u8) { str_at(unchecked (s.ptr + k), s.len - k) }
head := fn(s : str, n : usize) -> Slice(u8) { str_at(s.ptr, n) }
main := fn() -> u64 {
  t := tail("xxhello", 2)
  h := head("xyz", 1)
  if t.len != 5 or t[0] != 104 { return 1 }
  if h.len != 1 or h[0] != 120 { return 2 }
  42
}
## expect: run 42
