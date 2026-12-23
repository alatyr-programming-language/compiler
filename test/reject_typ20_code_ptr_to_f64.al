## e2e / issue #2057 — Types §4.4 (TYP-20): whether a code pointer `fn(…)` counts as a pointer type is
## open (spec#266), so a `bitcast` between it and `f64` is refused as undecided, not given a meaning.
##
## Parent `89cf5a14` (x86_64, omen): `check` accepted it.
one := fn(a : u64) -> u64 { a }
main := fn() -> u64 {
  h : fn(u64) -> u64 = one
  f := unchecked bitcast(f64, h)
  42
}
## expect: reject "or a CODE POINTER and a FLOATING-POINT type is refused" "at line 8"
