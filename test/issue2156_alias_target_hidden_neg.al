## #2156 — a compiler limitation, refused with its line: the alias `z` is erased to `loc`, and a local hides
## `loc` here. The call answered 0 for 5 on x86_64.
S := struct { a : u64, b : u64 }
loc := fn(n : u64) -> S { return S(a = n, b = n + 1) }
z := loc
main := fn() -> u64 {
  loc : u64 = 3
  z(4).b + loc - 3
}
## expect: reject "a function whose own name a local hides here"
