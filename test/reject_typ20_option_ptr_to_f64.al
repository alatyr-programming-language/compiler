## e2e / issue #2057 — Types §4.4 (TYP-20): whether an `Option(ptr(T))` counts as a pointer type is
## open (spec#266), so a `bitcast` between it and `f64` is refused as undecided, not given a meaning.
##
## Parent `89cf5a14` (x86_64, omen): `check` accepted it.
main := fn() -> u64 {
  x : u64 = 42
  o : Option(ptr(u64)) = Option(ptr(u64)).Some(ptr(x))
  f := unchecked bitcast(f64, o)
  42
}
## expect: reject "or a CODE POINTER and a FLOATING-POINT type is refused" "at line 8"
