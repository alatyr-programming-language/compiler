## sema — a value named `fence` is no function: `fence(…)` is the built-in, which takes no `relaxed`.
fence : u64 = 42
main := fn() -> u64 { fence(Ordering.relaxed); fence }
## expect: reject
