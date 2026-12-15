## #2055 / Memory §4.5, MEM-17, with #1719 (fail closed): a program declaration of `str_at` taking
## `p : ptr(u8)` provably accepts a byte view's `s.ptr` and the byte offset `unchecked (s.ptr + k)`, since
## the sum has `p`'s type. This is how `lib/base/str.al` reads when it is checked on its own. Before the
## fix both calls were refused as a type mismatch: `s.ptr` spells its `u8` without text, and the sum had
## no spelling at all. The declaration answers only its count: the offset's value is
## test/mem17_ptr_offset_forms.al's, and no signature here carries a view, so every function stays on
## the shared IR path (#1622).
str_at := fn(p : ptr(u8), n : usize) -> u64 {
  u64(n)
}

tail := fn(s : str, k : usize) -> u64 {
  str_at(unchecked (s.ptr + k), s.len - k)
}

head := fn(s : str, n : usize) -> u64 {
  str_at(s.ptr, n)
}

main := fn() -> u64 {
  t := tail("xxhello", 2)
  h := head("xyz", 1)
  t * 8 + h + 1
}
## expect: run 42
