## expect: run 42
## #2193, Control Flow §7.2, Functions §2.3: a `break` value that calls through a function value, whose result
## is the one its `fn` type or its lambda declares: `u64`, `u8`, `bool` and `f64`, a named function bound to
## a local, an operand, and an element of an array of functions.

add2 := fn(x : u64) -> u64 { x + 2 }
add3 := fn(x : u64) -> u64 { x + 3 }
main := fn() -> u64 {
  g := fn(x : u64) -> u64 { x + 2 }
  a : u64 = loop { break g(40) }
  if a != 42 { return 1 }
  b : u64 = loop { break g(39) + 1 }
  if b != 42 { return 2 }
  h := add2
  c : u64 = loop { break h(40) }
  if c != 42 { return 3 }
  small := fn(x : u64) -> u8 { u8(x + 2) }
  d : u8 = loop { break small(40) }
  if u64(d) != 42 { return 4 }
  is40 := fn(x : u64) -> bool { x == 40 }
  e : bool = loop { break is40(40) }
  if not e { return 5 }
  half := fn(x : f64) -> f64 { x + 0.5 }
  f : f64 = loop { break half(1.5) }
  if f != 2.0 { return 6 }
  fs : [fn(u64) -> u64; 2] = [add3, add2]
  i : u64 = loop { break fs[1](40) }
  if i != 42 { return 7 }
  42
}
