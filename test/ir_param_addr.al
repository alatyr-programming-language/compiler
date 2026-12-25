## #2239: `ptr(p)` of an aggregate parameter. Of an `in out` one it is the caller's place (Functions §2.1),
## so a write through it reaches the caller and `p` reads it back; of an `in` one it is the address of the
## callee's own value (§4.1).
V := struct { base : u64, len : u64, cap : u64 }
len_of := fn(v : ptr(V)) -> u64 { deref(v).len }
grow := fn(v : ptr(mut V), n : u64) { v.len = v.len + n }
push := fn(in out v : V, x : u64) -> u64 {
  before := len_of(ptr(v))
  v.len = v.len + x
  grow(ptr(mut v), 2)
  before * 100 + v.len
}
rd := fn(v : V, k : u64) -> u64 { p := ptr(v); len_of(p) + deref(p).cap + v.base + k }
both := fn(v : V, in out w : V) -> u64 {
  grow(ptr(mut w), 1)
  len_of(ptr(v)) * 100 + len_of(ptr(w))
}
main := fn() -> u64 {
  mut a := V(base = 1, len = 3, cap = 8)
  if push(a, 4) != 309 { return 1 }
  if a.len != 9 or a.base != 1 or a.cap != 8 { return 2 }
  if rd(a, 5) != 23 { return 3 }
  b := V(base = 0, len = 7, cap = 0)
  if both(b, a) != 710 { return 4 }
  if a.len != 10 or b.len != 7 { return 5 }
  42
}
## expect: run 42
