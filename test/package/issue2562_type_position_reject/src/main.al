Box := struct { a : u64, b : u64, c : u64 }
take := fn(T : type, v : Box) -> u64 { v.a + v.c }
main := fn() -> u64 {
  take(u64, nope)
}
## expect: reject "at line 4"
