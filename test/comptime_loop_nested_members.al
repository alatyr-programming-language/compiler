## #2371, Comptime §5.1/§8.3 — a comptime loop's variable keeps its own member inside a nested loop. Every
## backend kept one slot for "the current member", so `f` read inside the inner loop was `g`'s member.
## Each function writes one digit per (outer, inner) pair, so a mixed-up binding changes the number.
In := struct { a : u64, mut b : u64 }
Out := struct { p : In, q : In }
E := enum { A, B }
## The names (1221), the `mut` flags (2211) and the values (111222) of the OUTER member, read inside.
outer := fn(T : type, v : T) -> u64 {
  mut r : u64 = 0
  comptime for f in typeinfo(T).fields {
    comptime for g in typeinfo(T).fields {
      if f.name == g.name { r = r * 10 + 1 } else { r = r * 10 + 2 }
    }
  }
  comptime for f in typeinfo(T).fields {
    comptime for g in typeinfo(T).fields {
      if f.mutable { r = r * 10 + 1 } else { r = r * 10 + 2 }
    }
  }
  comptime for f in typeinfo(T).fields {
    comptime for g in typeinfo(T).fields { r = r * 10 + v.(f) }
    r = r * 10 + v.(f)
  }
  r
}
## An inner loop over the OUTER member's own type.
types := fn(T : type) -> u64 {
  mut r : u64 = 0
  comptime for f in typeinfo(T).fields {
    comptime for g in typeinfo(f.type).fields { r = r * 10 + 1 }
    r = r * 10 + 2
  }
  r
}
variants := fn(T : type, v : T) -> u64 {
  mut r : u64 = 0
  comptime for f in typeinfo(T).variants {
    comptime for g in typeinfo(T).variants {
      if f.name == g.name { r = r * 10 + 1 } else { r = r * 10 + 2 }
    }
  }
  r
}
main := fn() -> u64 {
  i := In(a = 1, b = 2)
  if outer(In, i) != 12212211111222 { return 1 }
  if types(Out) != 112112 { return 2 }
  if variants(E, E.A) != 1221 { return 3 }
  42
}
## expect: run 42
