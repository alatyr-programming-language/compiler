## DEFER (§9.3): the `defer { … }` BLOCK form — S1 then S2 run TOGETHER as ONE LIFO unit (in order).
## The block's statements are ordinary statements: `f` runs them on exit via the drain (calling mark(1)
## then mark(2) → ACC base-10 = 12), and `main` observes ACC AFTER `f` returned (defer semantics: the
## return VALUE is eval'ed before the drain; read the global after). If the block ran as two SEPARATE
## defers or in REVERSE order, ACC would be 21; if dropped, 0.
## Issue #1530 / Memory §5.8 (SYN-10) — the other actions without a value drain first, LIFO, and leave ACC
## at 0: an `if` without `else` (0 -> 3), an assignment (3 -> 6), a discarded value (6 -> 0). Losing the `if`
## or the assignment traps in `take6`, losing the discard exits 100.
mut ACC : u64 = 0
mark := fn(n : u64) { ACC = ACC * 10 + n }
take6 := fn() -> u64 { ACC = ACC - 6 ; 7 }
f := fn() -> u64 {
  defer { mark(1); mark(2) }
  defer { _ := take6() }
  defer { ACC = ACC * 2 }
  defer {
    if ACC == 0 { ACC = 3 }
  }
  return ACC
}
main := fn() -> u64 { _ := f() ; return ACC }