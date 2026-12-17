## e2e / issue #2057 — Types §4.4 (TYP-20): a `bitcast` from `f64` to a pointer is ill-formed, even at
## equal bit-width and inside an `unchecked` grant (the program of #1789).
##
## Parent `76b3d031` (x86_64, omen): `check` rc 0, built and ran to 42 where a refusal was due.
S := struct { a : u64 }
main := fn() -> u64 {
  x : f64 = 1.5
  p := unchecked bitcast(ptr(S), x)
  42
}
## expect: reject "and a FLOATING-POINT type is ill-formed" "at line 8"
