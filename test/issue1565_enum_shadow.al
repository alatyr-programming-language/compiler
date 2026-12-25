## e2e / #1565 — a parameter that shadows an enum constant is the parameter (Modules §3), copied whole into
## a local before it is matched, in a function that also takes a module global's address. The legacy
## emitter, which that address chose, copied the constant and answered 3.
mut G : u64 = 0
E := enum { X(u64), Y }
K := E.X(3)
f := fn(K : E) -> u64 {
  g := ptr(G)
  k : E = K
  match k {
    E.X(v) => { return v }
    E.Y => { return 0 }
  }
}
main := fn() -> u64 { return f(E.X(42)) }
## expect: run 42
