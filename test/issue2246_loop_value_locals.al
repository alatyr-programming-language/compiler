## expect: run 42
## #2246, Control Flow §6, Declarations §6.1: the body of a value loop is a block, so a local it declares has
## its own storage and type, and one of the same name outside keeps both. The name is that of an outer
## local, a parameter, a constant or a later local; the type is the same, a `str` or a struct; the
## inner one is read from the outer one, declared in a nested loop, or left by a `for`.

P := struct { a : u64, b : u64 }
K : u64 = 2
mk := fn(x : u64) -> P { P(a = x, b = 2) }
par := fn(k : u64) -> u64 {
  x : u64 = loop {
    k : u64 = 40
    break k
  }
  x + k
}
early := fn() -> u64 {
  k : u64 = 2
  x : u64 = loop {
    k := k + 38
    break k
  }
  x + k
}
later := fn() -> u64 {
  x : u64 = loop {
    k : u64 = 40
    break k
  }
  k : u64 = 2
  x + k
}
nested := fn() -> u64 {
  k : u64 = 5
  x : u64 = loop {
    k : u64 = loop {
      k : u64 = 7
      break k + 1
    }
    break k * 2
  }
  x + k + 21
}
other_type := fn() -> u64 {
  k : str = "ab"
  x : u64 = loop {
    k : u64 = 40
    break k
  }
  x + k.len
}
other_struct := fn() -> u64 {
  p : u64 = 2
  x : u64 = loop {
    p := mk(38)
    break p.a + p.b
  }
  x + p
}
constant := fn() -> u64 {
  x : u64 = loop {
    K : u64 = 40
    break K
  }
  x + K
}
two_types := fn() -> u64 {
  a : u64 = loop {
    k : u64 = 20
    break k
  }
  b : str = loop {
    k : str = "abcdef"
    break k
  }
  a + b.len + 16
}
in_for := fn() -> u64 {
  i : u64 = 2
  x : u64 = loop {
    mut t : u64 = 30
    for i in 0..5 { t += u64(i) }
    break t
  }
  x + i
}
in_if := fn() -> u64 {
  k : u64 = 2
  x : u64 = loop {
    if k == 2 {
      k : u64 = 40
      break k
    }
    break 9
  }
  x + k
}
main := fn() -> u64 {
  if par(2) != 42 { return 1 }
  if early() != 42 { return 2 }
  if later() != 42 { return 3 }
  if nested() != 42 { return 4 }
  if other_type() != 42 { return 5 }
  if other_struct() != 42 { return 6 }
  if constant() != 42 { return 7 }
  if two_types() != 42 { return 8 }
  if in_for() != 42 { return 9 }
  if in_if() != 42 { return 10 }
  42
}
