## #2570 — a primitive type a local lambda's body passes to a generic function is a type argument, not a
## captured name; a name of the enclosing function beside it is still captured.
pick := fn(T : type, a : T, b : T) -> T { a }
chars := fn(T : type, a : T, s : str) -> usize { s.len }
main := fn() -> u64 {
  k : u64 = 2
  f := fn(x : u64) -> u64 { pick(u64, x, 3) + k }
  g := fn(x : u8) -> u8 {
    y := pick(u8, x, 3)
    y
  }
  h := fn(s : str) -> usize { chars(str, s, s) }
  w := fn(x : u64) -> u64 { size(u32) + x }
  if w(1) != 5 { return 3 }
  if g(200) != 200 { return 1 }
  if h("abc") != 3 { return 2 }
  f(40)
}
## expect: run 42
