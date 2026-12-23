## Issue #1530 — Memory §5.8 (SYN-10): a deferred block that ends in an `if` whose every arm ends in a
## value has that value (Functions §3.3), so it is refused like a bare call.
mut FLAG : u64 = 0
mark := fn(n : u64) -> u64 { FLAG = FLAG + n ; 7 }
main := fn() -> u64 {
  defer {
    if FLAG == 0 { mark(1) } else { mark(2) }
  }
  0
}
## expect: reject "HAS A VALUE" "at line 7"
