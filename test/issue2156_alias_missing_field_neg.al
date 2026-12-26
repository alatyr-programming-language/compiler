## #2156 / Modules §4.1 — a field the result of a call through an alias does not have is refused, as it is for the
## direct call `loc(1).c`.
## expect: reject "unbound name at line 10"
S := struct { a : u64, b : u64 }
loc := fn(n : u64) -> S { return S(a = n, b = n + 1) }
z := loc
add := fn(n : u64) -> u64 { return n }
q := add
main := fn() -> u64 {
  q(z(1).c)
}
