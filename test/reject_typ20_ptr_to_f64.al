## e2e / issue #2057 — Types §4.4 (TYP-20): a `bitcast` from a pointer to `f64` is ill-formed, even at
## equal bit-width and inside an `unchecked` grant. The crossing goes through `usize` in two steps.
##
## Parent `76b3d031` (x86_64, omen): `check` rc 0, built and ran to 42 where a refusal was due.
main := fn() -> u64 {
  x : u64 = 42
  p := ptr(x)
  f := unchecked bitcast(f64, p)
  42
}
## expect: reject "and a FLOATING-POINT type is ill-formed" "at line 8"
