## e2e CHECK-REJECT (#2579) — a `mut` value has no compile-time value (Memory §2.2), so it initializes
## no other module value: `b` started at zero, with no diagnostic.
mut a : u64 = 40
mut b := a + 2
main := fn() -> u64 { b }
## expect: reject "a module-level initializer must have a value at compile time"
