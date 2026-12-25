module m
pub Node := struct { a : u64, c : u64, b : u64 }
pub own := fn() -> u64 {
  t := Node(b = 7, a = 1, c = 2)
  t.b + t.c
}

module main
Leaf := struct { b : u64, a : u64 }
Node := Leaf
rd := fn(p : Leaf) -> u64 { p.b }
main := fn() -> u64 {
  n := Node(a = 9, b = 5)
  if rd(n) != 5 { return 1 }
  if rd(Node(a = 8, b = 6)) != 6 { return 2 }
  q := m::Node(b = 4, a = 3, c = 1)
  if q.b != 4 { return 3 }
  33 + n::nine() - 9 + m::own()
}
## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject
