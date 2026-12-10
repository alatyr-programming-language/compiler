## #878 / Types §4.2 (narrow row): a checked narrowing traps when the value does not fit. 810 does not
## fit `u8`, so `u8(x)` over a 16-bit parameter traps on every backend. The twins once fell back to
## their legacy path for a `u16` parameter and truncated, answering 810 & 0xFF = 42.
f := fn(x : u16) -> u8 { u8(x) }
main := fn() -> u64 { u64(f(810)) }
## expect: trap
