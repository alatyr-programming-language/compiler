Key := struct { a : u64, b : u64 }
E := enum { Q(Key, u64), B }
f := fn(e : E) -> u64 {
  match e {
    Q(_, 1) => 2
    Q(_, _) => 3
    B => 4
  }
}
pub run := fn() -> u64 { f(E.Q(Key(a = 7, b = 5), 1)) }
## expect: reject
