## #2570 — a primitive type's name is not a keyword (Grammar §2.3): a lambda captures an enclosing local
## or parameter that has one, wherever the body reads it.
## A control: main answers the same before #2570.
P := struct { a : u64, b : u64 }
twice := fn(n : u64) -> u64 { n * 2 }
by_param := fn(bool : u64) -> u64 {
  g := fn(x : u64) -> u64 { twice(bool) + x }
  g(2)
}
main := fn() -> u64 {
  u8 : u64 = 8
  str : u64 = 40
  f := fn(x : u64) -> u64 {
    mut p := P(a = 0, b = 0)
    p.a = u8
    p.a + x
  }
  g := fn(x : u64) -> u64 {
    mut s : u64 = 0
    for i in 0..u8 { s += 1 }
    s + x
  }
  h := fn(x : u64) -> u64 { x + str }
  if f(1) != 9 { return 1 }
  if g(1) != 9 { return 2 }
  if by_param(20) != 42 { return 3 }
  h(2)
}
## expect: run 42
