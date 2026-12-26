Leaf := struct { b : u64, a : u64 }
Node := Leaf
Tag := brand(Leaf)
Far := a::deep::Far
rd := fn(h : usize) -> u64 { p : ptr(Node) = unchecked bitcast(ptr(Node), h)
  deref(p).b
}
rt := fn(h : usize) -> u64 { p : ptr(Tag) = unchecked bitcast(ptr(Tag), h)
  deref(p).b
}
lit := fn() -> u64 { t := Node(b = 5, a = 9)
  t.b
}
swap := fn() -> u64 { t := Node(a = 9, b = 5)
  t.b
}
qual := fn() -> u64 { t := m::Node(b = 7, a = 1)
  t.b
}
far := fn() -> u64 { t := Far(c = 1, a = 9, b = 5)
  t.b * 10 + t.c
}
bad := fn(got : u64, want : u64) -> u64 { if got == want { 0 } else { 1 } }
leaf := fn() -> u64 {
  mut t : Leaf = Leaf(b = 40, a = 2)
  bad(rd(unchecked bitcast(usize, ptr(t))), 40) + bad(rt(unchecked bitcast(usize, ptr(t))), 40)
}
main := fn() -> u64 {
  if leaf() != 0 { return 1 }
  if far() != 51 { return 2 }
  if lit() != 5 { return 5 }
  if swap() != 5 { return 7 }
  if qual() != 7 { return 8 }
  42 + m::own() + n::own_n()
}
## Compiled alone (the corpus walk), this file names modules it does not have.
## expect: reject
