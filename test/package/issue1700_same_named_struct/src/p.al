(S, add) := a
pointee := fn(p : ptr(S)) -> u64 { q : ptr(S) = p ; deref(q).m }
pub projected := fn(n : u64) -> u64 { mut s := S(n = 2, m = 3) ; if n == 0 { add(s.n, 1) } ; s.n + pointee(ptr(s)) }
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject
