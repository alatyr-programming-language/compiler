## e2e CHECK-REJECT (#2579) — nothing runs before the program starts (Memory §2.2), so a `mut` module
## value cannot start at a function's result: it started at zero, with no diagnostic.
twice := fn(x : u64) -> u64 { x * 2 }
mut a := twice(21)
main := fn() -> u64 { a }
## expect: reject "a module-level initializer must have a value at compile time"
