## #2397, Comptime §4 — a reflected member count is a comptime `usize` in value position too. x86_64
## answered 0 and the other backends trapped; the same expression was right in a guard and a loop bound.
Three := struct { a : u64, b : u64, c : u64 }
E := enum { A, B, C, D }
fields := fn(T : type) -> usize { return typeinfo(T).fields.len }
variants := fn(T : type) -> usize { typeinfo(T).variants.len }
length := fn(T : type) -> usize {
  n := typeinfo(T).n
  n
}
## Not generic, so the shared IR takes it: the count is a constant there too.
direct := fn() -> u64 { u64(typeinfo(Three).fields.len) * 10 + u64(typeinfo(E).variants.len) * 2 + u64(typeinfo([u16; 4]).n) }
main := fn() -> u64 {
  if direct() != 42 { return 4 }
  if fields(Three) != 3 or variants(E) != 4 or length([u8; 7]) != 7 { return 1 }
  if typeinfo(Three).fields.len != 3 { return 2 }
  a : usize = typeinfo(E).variants.len + 1
  if a != 5 { return 3 }
  u64(typeinfo(Three).fields.len) * 10 + u64(typeinfo([u16; 12]).n)
}
## expect: run 42
