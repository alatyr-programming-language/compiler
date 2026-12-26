## expect: run 42
## #2246, Control Flow §6: a value loop inside a larger expression, an argument of a generic call and an
## operand, has a local in its body, a scalar and a `str`. The parent failed both at the linker.

same := fn(T : type, v : T) -> T { v }
main := fn() -> u64 {
  a : u64 = same(u64, loop {
    k : u64 = same(u64, 30)
    break k
  })
  b : u64 = 6 + loop {
    s : str = "abcdef"
    break same(u64, u64(s.len))
  }
  a + b
}
