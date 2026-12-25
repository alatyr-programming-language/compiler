## #2372, Comptime §3.3/§5.4 — a comptime loop calls a generic and leaves its type argument out: it is the
## member's type, inferred from the projection `v.(f)`.
P := struct { x : u64, y : u8, z : bool }
one := fn(T : type, v : T) -> u64 { comptime if T == bool { return 100 } else { return u64(v) } }
total := fn(T : type, v : T) -> u64 {
  mut r : u64 = 0
  comptime for f in typeinfo(T).fields { r = r + one(v.(f)) }
  r
}
main := fn() -> u64 {
  if total(P, P(x = 7, y = 35, z = true)) != 142 { return 1 }
  42
}
## expect: run 42
