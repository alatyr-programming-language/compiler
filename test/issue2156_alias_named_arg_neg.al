## #2156 — a compiler limitation, refused with its line: named arguments through an alias of a function. The
## call parses as a struct literal of `z`, and its value read 0 for 5 on x86_64.
loc := fn(n : u64, k : u64) -> u64 { return n + k }
z := loc
main := fn() -> u64 { loc(0, 0) + z(n = 3, k = 2) }
## expect: reject "named arguments in a call through an alias of a function"
