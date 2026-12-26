## Compiled alone (the corpus walk), this file is the same program without `m`.
## expect: run 42
## #2156 / Declarations §5 — `Z` is an alias of this module's struct `Pt`. The function `m::Pt` is not in scope
## here, so `Z(…)` with named arguments is a struct literal.
Pt := struct { a : u64, b : u64 }
Z := Pt
main := fn() -> u64 {
  v := Z(a = 37, b = 5)
  v.a + v.b
}
