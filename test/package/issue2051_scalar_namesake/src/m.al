pub Key := u64
pub Tag := brand(u64)
pub E := enum { Q(Key, u64), B }
pub G := enum { Q(Tag, u64), B }
pub mk := fn(n : u64) -> E { E.Q(n, n + 1) }
pub mg := fn(n : u64) -> G { G.Q(Tag(n), n + 1) }
f := fn(e : E) -> u64 {
  match e {
    Q(_, 5) => 2
    Q(4, _) => 3
    Q(_, _) => 5
    B => 4
  }
}
g := fn(e : G) -> u64 {
  match e {
    Q(_, 5) => 6
    Q(_, _) => 1
    B => 4
  }
}
pub run := fn() -> u64 { f(mk(4)) * 10 + f(mk(9)) + g(mg(9)) }
## Compiled alone (the corpus walk), this module file is a program with no entry declaration.
## expect: reject
