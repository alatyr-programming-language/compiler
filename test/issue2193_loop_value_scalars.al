## expect: run 42
## #2193, #2245: every one-word `break` value is carried whole, whatever its shape: a call returning `u8`,
## `bool`, a brand or a pointer, the arms of a value `if`, a field of a call's result, and a struct of one
## word read from a local. #2246, Control Flow §6: the body of a value loop is a block, so each local declared
## there has its own storage: a scalar in each of two loops, a `str`, a struct, one in a nested loop and one
## in a returned loop. The two scalars answered 80 for 42, the `str` lost its length and the struct crashed.

F := brand(u64)
P := struct { a : u64, b : u64 }
One := struct { n : u64 }
small := fn(x : u8) -> u8 { x + 1 }
yes := fn(x : u64) -> bool { x == 1 }
mark := fn(x : u64) -> F { F(x) }
same := fn(p : ptr(u64)) -> ptr(u64) { p }
pair := fn(x : u64) -> P { P(a = x, b = 9) }
left := fn(x : u64) -> u64 { x + 2 }
main := fn() -> u64 {
  v : u64 = 5
  one := One(n = 6)
  a : u8 = loop { break small(1) }
  b : bool = loop { break yes(1) }
  c : F = loop { break mark(20) }
  d : ptr(u64) = loop { break same(ptr(v)) }
  e : u64 = loop { break if b { left(3) } else { left(90) } }
  f : u64 = loop { break pair(4).a }
  o : One = loop { break one }
  if not b { return 1 }
  if u64(a) + u64(c) + deref(d) + e + f + o.n != 42 { return 2 }
  x : u64 = loop {
    k : u64 = 2
    break k
  }
  y : u64 = loop {
    j : u64 = 10
    break j
  }
  z : usize = loop {
    s : str = "abcdef"
    break s.len
  }
  w : u64 = loop {
    p := P(a = 8, b = 3)
    break p.a + p.b
  }
  q : u64 = loop {
    m : u64 = loop {
      i : u64 = 4
      break i
    }
    break m
  }
  return loop {
    r : u64 = x + y + u64(z) + w + q + 9
    break r
  }
}
