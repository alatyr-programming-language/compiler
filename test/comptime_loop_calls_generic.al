## #2372, Comptime §5.4/§8.3 — a comptime loop calls ANOTHER generic at each member's type. x86_64 made an
## instance only of the loop's own function, so the program did not link (`undefined reference to
## 'one__u64'`). `two` reaches `one` through a second generic; `whole` loops in a function with no type
## parameter of its own.
P := struct { x : u64, y : u8 }
one := fn(T : type, v : T) -> u64 { u64(v) }
two := fn(T : type, v : T) -> u64 { one(T, v) + 1 }
total := fn(T : type, v : T) -> u64 {
  mut r : u64 = 0
  comptime for f in typeinfo(T).fields { r = r * 10 + two(f.type, v.(f)) }
  r
}
wide := fn(T : type, v : T) -> u64 { u64(v) * 2 }
whole := fn(p : P) -> u64 {
  mut r : u64 = 0
  comptime for f in typeinfo(P).fields { r = r + wide(f.type, p.(f)) }
  r
}
main := fn() -> u64 {
  p := P(x = 1, y = 3)
  if total(P, p) != 24 { return 1 }
  if whole(p) != 8 { return 2 }
  42
}
## expect: run 42
