## expect: run 42
## #1700 control: a module global given to `in out` is not judged by a local of its name whose block has
## ended (Declarations §6.1). The rule is `check`'s, so `judged` only has to be accepted and built; the
## value of a name after its shadow's block is `issue1867_if_block_shadow`'s to hold.

add := fn(in out x : u64, by : u64) { x = x + by }
mut g : u64 = 40
judged := fn(n : u64) -> u64 {
  if n == 2 {
    mut g : u32 = 3
    g = g + 1
    if g != 4 { return 1 }
  }
  add(g, n)
  g
}
main := fn() -> u64 {
  add(g, 2)
  n := g
  if n != 42 { return judged(n) }
  n
}
