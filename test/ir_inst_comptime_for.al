## Shared IR: `comptime for` over a type's members in a generic instance (Comptime §8.3, §5.4; #1994). The
## body is built once per member, with the member's type and its value written out.
P := struct { x : u64, y : u64, neg : i64, k : u64 }
In := struct { a : u64, b : u64 }
Out := struct { p : In, n : u64 }
E := enum { A, B(u64), Cd }

## `f.type` and `v.(f)`: the function recurses at each member's own type.
total := fn(T : type, v : T) -> u64 {
  comptime match typeinfo(T) {
    Scalar(_, k) => comptime match k {
      Int => { return u64(i64(v) + 100) }
      _ => { return u64(v) }
    }
    _ => {
      mut r : u64 = 0
      comptime for f in typeinfo(T).fields {
        r = r + total(f.type, v.(f))
      }
      return r
    }
  }
}
## A scalar has no members, so its body is built zero times.
count := fn(T : type, v : T) -> u64 {
  mut r : u64 = 0
  comptime for f in typeinfo(T).fields { r = r + 1 }
  r
}
## A `return` in one member's copy leaves the function.
same := fn(T : type, a : T, b : T) -> bool {
  comptime for f in typeinfo(T).fields {
    if a.(f) != b.(f) { return false }
  }
  true
}
variants := fn(T : type, v : T) -> u64 {
  mut r : u64 = 0
  comptime for w in typeinfo(T).variants { r = r + 1 }
  r
}
## A loop and a local of the body's own, once per member, inside a loop that runs.
rounds := fn(T : type, v : T) -> u64 {
  mut r : u64 = 0
  mut i : u64 = 0
  while i < 2 {
    comptime for f in typeinfo(T).fields {
      mut left := v.(f)
      while left > 0 {
        left = left - 1
        if left == 2 { continue }
        r = r + 1
      }
    }
    i = i + 1
  }
  r
}
main := fn() -> u64 {
  p := P(x = 7, y = 20, neg = -4, k = 1)
  if total(P, p) != 7 + 20 + 96 + 1 { return 1 }
  o := Out(p = In(a = 3, b = 4), n = 9)
  if total(Out, o) != 16 { return 2 }
  if count(P, p) != 4 { return 3 }
  if count(u64, 5) != 0 { return 4 }
  if not same(In, In(a = 1, b = 2), In(a = 1, b = 2)) { return 5 }
  if same(In, In(a = 1, b = 2), In(a = 1, b = 3)) { return 6 }
  if variants(E, E.B(1)) != 3 { return 7 }
  if rounds(In, In(a = 3, b = 4)) != 10 { return 8 }
  42
}
## expect: run 42
