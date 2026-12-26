## #2156 / Modules §4.1 — a call through an alias is checked as the call of the function: `loc` returns a
## struct, so it does not initialize a `u64`. It was accepted and answered 4. The refusal names the call.
S := struct { a : u64, b : u64 }
loc := fn(n : u64) -> S { return S(a = n, b = n + 1) }
z := loc
main := fn() -> u64 {
  x : u64 = z(4)
  x
}
## expect: reject "type mismatch at line 7"
