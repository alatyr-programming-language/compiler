## #2373 — `f.name` as an ordinary `str` value, bound and passed, in a program that does not use the
## renderer: x86_64 pointed at a name cell only the renderer's programs had, and did not link.
P := struct { x : u64, neg : u64 }
total := fn(s : str) -> u64 { u64(s.len) }
lengths := fn(T : type, v : T) -> u64 {
  mut r : u64 = 0
  comptime for f in typeinfo(T).fields {
    n : str = f.name
    r = r * 5 + u64(n.len) + total(f.name) + (u64(n[0]) - 110)
  }
  r
}
main := fn() -> u64 {
  n := lengths(P, P(x = 1, neg = 2))
  if n != 66 { return n }
  42
}
## expect: run 42
