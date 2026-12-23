## e2e / issue #1780 — Memory §4.5: reading a pointer out as an integer VALUE is ill-formed outside an
## `unchecked` grant. The grant on the left-hand address does not cover the right-hand operand.
##
## Parent `89cf5a14` (x86_64, omen): `check` accepted it.
main := fn() -> u64 {
  s := "ab"
  mut slot : usize = 0
  slot = unchecked bitcast(usize, s.ptr) - bitcast(usize, s.ptr)
  u64(slot)
}
## expect: reject "between a POINTER and an INTEGER outside `unchecked`" "at line 8"
