## e2e / issue #1780 — Memory §4.5: fabricating a pointer from an integer is ill-formed outside an
## `unchecked` grant.
##
## Parent `89cf5a14` (x86_64, omen): `check` accepted it.
main := fn() -> u64 {
  n : usize = 4096
  p := bitcast(ptr(u64), n)
  42
}
## expect: reject "between a POINTER and an INTEGER outside `unchecked`" "at line 7"
