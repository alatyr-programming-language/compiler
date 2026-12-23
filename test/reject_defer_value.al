## Issue #1530 — Memory §5.8 (SYN-10): a deferred action that has a value is ill-formed. `mark` returns a
## `u64` that nothing receives, so the bare form is refused at the action; `defer { _ := mark() }` is the
## spelling that discards it (`defer_discarded_value`).
mut FLAG : u64 = 0
mark := fn() -> u64 { FLAG = 1 ; 7 }
main := fn() -> u64 {
  defer mark()
  0
}
## expect: reject "HAS A VALUE" "at line 7"
