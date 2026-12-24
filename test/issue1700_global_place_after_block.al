## expect: run 42
## #1700 control: a module global given to `in out` is not judged by a local of its name whose block has
## ended (Declarations §6.1).

add := fn(in out x : u64, by : u64) { x = x + by }
mut g : u64 = 40
main := fn() -> u64 {
  n : u64 = 2
  if n == 2 {
    mut g : u32 = 3
    g = g + 1
    if g != 4 { return 1 }
  }
  add(g, n)
  g
}
