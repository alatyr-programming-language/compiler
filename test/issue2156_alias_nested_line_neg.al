## #2156 — an alias call that is an argument of another one: the refusal names the line of the call.
## expect: reject "at line 9"
S := struct { a : u64, b : u64 }
loc := fn(n : u64) -> S { return S(a = n, b = n + 1) }
z := loc
add := fn(n : u64) -> u64 { return n }
q := add
main := fn() -> u64 {
  q(z(1))
}
