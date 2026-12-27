Box := struct { a : u64, b : u64, c : u64 }
take := fn(T : type, v : Box) -> u64 { v.a + v.c }
main := fn() -> u64 {
  v := Box(a = 40, b = 7, c = 2)
  take(u64, v)
}
## expect: run 42
