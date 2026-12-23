## Issue #1530 — Memory §5.8 (SYN-10): the deferred actions that have no value stay well-formed. A call of
## a procedure, a block that discards its value with `_ :=`, a block that ends in an assignment, and a
## block whose last `if` has no `else` all register and drain LIFO:
## ACC = 0 -> 1 (if) -> 1 * 2 + 3 = 5 (assignment) -> 5 * 4 = 20 (discard) -> 20 * 2 + 2 = 42 (procedure).
mut ACC : u64 = 0
finish := fn() { ACC = ACC * 2 + 2 }
quad := fn() -> u64 { ACC = ACC * 4 ; 7 }
body := fn() -> u64 {
  defer finish()
  defer { _ := quad() }
  defer { ACC = ACC * 2 + 3 }
  defer {
    if ACC == 0 { ACC = 1 }
  }
  0
}
main := fn() -> u64 {
  r := body()
  ACC + r
}
## expect: run 42
