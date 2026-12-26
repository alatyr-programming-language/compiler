## expect: run 42
## #1992 (Functions §5): a generic call that leaves its one type argument out. The shared IR reads it off
## the first value argument whose parameter is `T`: scalars of each width, a pointer, a
## struct (0 from a binding of it before, #2557), a shadowed name, and a call inside an instance.
## The effects of the arguments happen once, left to right.
W := struct { v : u64 }
id := fn(T : type, v : T) -> T { return v }
sz := fn(T : type, v : T) -> usize { size(T) }
nested := fn(T : type, n : u64, w : T) -> T { return id(w) }
third := fn(T : type, a : T, b : u64, c : u64) -> u64 { b * 10 + c }
bump := fn(in out n : u64) -> u64 { n = n * 2  n }
scalars := fn(a : u8, b : i16, c : u32, d : i64, p : ptr(u64)) -> u64 {
  if id(a) != 200 or id(b) != -3 or id(c) != 7 or id(d) != -9 { return 1 }
  if sz(a) != 1 or sz(b) != 2 or sz(c) != 4 or sz(d) != 8 { return 2 }
  if deref(id(p)) != 11 { return 3 }
  0
}
structs := fn(w : W) -> u64 {
  x := id(w)
  if x.v != 30 { return 4 }
  if nested(5, w).v != 30 { return 5 }
  0
}
shadow := fn(a : u8, c : bool) -> u64 {
  mut s : u64 = sz(a)
  if c { a : u32 = 7  s = s + sz(u32, a) * 10 }
  if s + sz(a) == 42 { 0 } else { 7 }
}
once := fn(k : u16) -> u64 {
  mut n : u64 = 1
  r := third(k, bump(n), bump(n))
  if r == 24 and n == 4 { 0 } else { 8 }
}
main := fn() -> u64 {
  x : u64 = 11
  s := scalars(200, -3, 7, -9, ptr(x))
  if s != 0 { return s }
  t := structs(W(v = 30))
  if t != 0 { return t }
  h := shadow(1, true)
  if h != 0 { return h }
  o := once(3)
  if o != 0 { return o }
  42
}
