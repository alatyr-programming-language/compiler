## #1701 control — what the refusal must leave alone: a place of the parameter own type (`u32` into
## `in out x : u32`, `u64` into `out r : u64`), and a narrower VALUE into an `in` parameter, which
## widens implicitly (Types §4.3). Each was accepted before and still runs.

bump := fn(in out x : u32) { x = x + 1 }
put := fn(out r : u64) { r = 30 }
add := fn(a : u64, b : u64) -> u64 { a + b }

main := fn() -> u64 {
  mut a : u32 = 10
  bump(a)
  mut b : u64 = 0
  put(b)
  c : u8 = 1
  add(u64(a) + b, c)
}
## expect: run 42
