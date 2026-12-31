## `aarch64-ir` (#2576): a call by argument names and one that omits an argument are rewritten before the
## generic instances are collected and typed, so the calls they become are built like written ones.
pick := fn(T : type, a : T, b : T) -> T { a }
combine := fn(a : u64, b : u64, c : u64) -> u64 { a - b - c }
add := fn(a : u64, b : u64 = 10) -> u64 { a + b }
main := fn() -> u64 {
  x := combine(c = 3, a = pick(u64, 50, 9), b = 5)
  if x != 42 { return 1 }
  y := add(a = 20) + add(b = 2, a = 10)
  if y != 42 { return 2 }
  42
}
## expect: run 42
