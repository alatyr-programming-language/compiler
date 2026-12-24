k := m
Tag := struct { a : u64, b : u64 }
bad := fn(got : u64, want : u64) -> u64 { if got == want { 0 } else { 1 } }
rd := fn(p : m::Leaf) -> u64 { p.b }
main := fn() -> u64 {
  x : m::Leaf = m::Node(a = 2, b = 11)
  y : m::Leaf = m::Node(b = 12, a = 3)
  z : m::Leaf = m::Tag(a = 4, b = 13)
  w : m::Leaf = k::Node(a = 5, b = 14)
  v := rd(m::Node(a = 6, b = 15))
  o := Tag(a = 7, b = 16)
  q := n::Node(a = 8, b = 17)
  42 + bad(x.b, 11) + bad(y.b, 12) + bad(z.b, 13) + bad(w.b, 14) + bad(v, 15) + bad(o.b, 16) + bad(q.b, 17) + bad(n::own(), 7)
}
## Compiled alone (the corpus walk), this file names modules it does not have.
## expect: reject
