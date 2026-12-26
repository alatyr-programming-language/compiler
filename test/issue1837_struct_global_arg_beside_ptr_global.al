## e2e / #1837 — an immutable struct global passed by value is its value (Functions §4.1), in functions
## that also take a module global's address. The legacy emitter, which that address chose, passed address
## 0 and the callee crashed.
mut G : u64 = 3
P := struct { a : u64, b : u64 }
K := P(a = 40, b = 2)
sum := fn(p : P) -> u64 { p.a + p.b }
twice := fn(p : P, q : P) -> u64 { p.a + q.b }
main := fn() -> u64 {
  g := ptr(G)
  if sum(K) != 42 { return 1 }
  if twice(K, K) != 42 { return 2 }
  if G != 3 { return 3 }
  sum(K)
}
## expect: run 42
