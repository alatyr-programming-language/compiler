pub E := enum { Some(u64), None }
pub f := fn(o : E) -> u64 {
  s := match o { Some(1) => S(a = 1, b = 2, c = 3); _ => S(a = 10, b = 20, c = 12) }
  s.a + s.b + s.c
}
S := struct { a : u64, b : u64, c : u64 }
## expect: reject "whose value is a `str`, a struct or another aggregate" "at line 3"
