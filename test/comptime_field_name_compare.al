## #2373, Comptime §5.1 — `f.name` is a comptime `str`: a comparison with it is decided per member, in a
## runtime `if`, in a value and in a `comptime if`. x86_64 answered `false` for every member and the other
## backends trapped.
P := struct { x : u64, neg : u64, nega : u64 }
## Three facts in one number: the runtime `if` (212), the `comptime if` (121), the member picked by name (9).
names := fn(T : type, v : T) -> u64 {
  mut r : u64 = 0
  mut p : u64 = 0
  comptime for f in typeinfo(T).fields { if f.name == "neg" { r = r * 10 + 1 } else { r = r * 10 + 2 } }
  comptime for f in typeinfo(T).fields { comptime if "neg" != f.name { r = r * 10 + 1 } else { r = r * 10 + 2 } }
  comptime for f in typeinfo(T).fields { if f.name == "nega" and v.(f) == 9 { p = p + v.(f) } }
  r * 10 + p
}
main := fn() -> u64 {
  if names(P, P(x = 9, neg = 9, nega = 9)) != 2121219 { return 1 }
  42
}
## expect: run 42
