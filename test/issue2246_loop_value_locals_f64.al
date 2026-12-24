## expect: run 42
## #2246, Control Flow §6, Declarations §6.1: the locals of a value loop's body in functions x86_64 lowers from
## the syntax tree, as an `f64` local makes it do: each has its own slot and type beside an outer local of
## its name.

P := struct { a : u64, b : u64 }
mk := fn(x : u64) -> P { P(a = x, b = 2) }
floating := fn() -> u64 {
  x : f64 = loop {
    a : f64 = 40.5
    break a + 1.5
  }
  if x == 42.0 { return 42 }
  1
}
shadowed := fn(z : f64) -> u64 {
  w : f64 = z
  k : u64 = 2
  x : u64 = loop {
    k : u64 = 40
    break k
  }
  if w == 1.0 { return x + k }
  1
}
retyped := fn(z : f64) -> u64 {
  w : f64 = z
  p : u64 = 2
  x : u64 = loop {
    p := mk(38)
    break p.a + p.b
  }
  if w == 1.0 { return x + p }
  1
}
two := fn(z : f64) -> u64 {
  w : f64 = z
  a : u64 = loop {
    k : u64 = 20
    break k
  }
  b : usize = loop {
    k : str = "abcdef"
    break k.len
  }
  if w == 1.0 { return a + u64(b) + 16 }
  1
}
main := fn() -> u64 {
  if floating() != 42 { return 1 }
  if shadowed(1.0) != 42 { return 2 }
  if retyped(1.0) != 42 { return 3 }
  if two(1.0) != 42 { return 4 }
  42
}
