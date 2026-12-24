## expect: reject "type mismatch" "at line 8"
## #1657, Types §4.1: the same for a program's own generic type, one argument deep.

Box := fn(T : type) -> type { struct { v : T } }
S := struct { a : u64 }
mk := fn(p : ptr(Box(u64))) -> Option(ptr(Box(u64))) { return Option(ptr(Box(u64))).Some(p) }
get := fn(p : ptr(Box(u64))) -> u64 {
  o : Option(ptr(Box(S))) = mk(p)
  match o {
    Some(q) => { return deref(q).v.a }
    None => { return 1 }
  }
}
main := fn() -> u8 {
  b := Box(u64)(v = 42)
  u8(get(ptr(b)))
}
