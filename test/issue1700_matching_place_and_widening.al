## expect: run 42
## #1700 control: a place of the parameter's own type binds `in out` and `out`; a by-value argument still
## widens (Types §4.3); a name bound twice at two types is judged by neither binding alone.

add := fn(in out x : u64, by : u64) { x = x + by }
set := fn(out x : u32) { x = 7 }
main := fn() -> u8 {
  mut a : u64 = 20
  mut b : u32 = 0
  set(b)
  add(a, b)
  if a > 0 {
    a : u32 = 5
    if a != 5 { return 1 }
  }
  add(a, 15)
  u8(a)
}
