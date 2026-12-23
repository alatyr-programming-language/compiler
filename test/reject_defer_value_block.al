## Issue #1530 — Memory §5.8 (SYN-10), the block form: `defer { … }` whose last statement is an expression
## with a value leaves that value unreceived. The earlier call is an ordinary discarded statement; only
## the block's end is refused.
mut FLAG : u64 = 0
mark := fn(n : u64) -> u64 { FLAG = FLAG + n ; 7 }
main := fn() -> u64 {
  defer {
    mark(1)
    mark(2)
  }
  0
}
## expect: reject "HAS A VALUE" "at line 9"
