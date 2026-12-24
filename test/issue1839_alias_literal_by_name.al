## #1839 / Types §9.3, Modules §4.1 — a struct literal through a type alias binds each field by its name, in
## any order, as the aliased struct's own literal does. `Node(a = 9, b = 5)` kept the written order, so `b`
## read 9 on every backend. `m`'s own `Node` stays `m`'s: a `module` line starts another scope.
## expect: run 42
module m
pub Node := struct { a : u64, b : u64 }
pub own := fn() -> u64 {
  t := Node(b = 7, a = 1)
  t.b
}
module issue1839_alias_literal_by_name
Leaf := struct { b : u64, a : u64 }
Node := Leaf
Alt := Leaf
main := fn() -> u64 {
  n := Node(a = 9, b = 5)
  if n.b != 5 { return 1 }
  x := Alt(a = 9, b = 6)
  if x.b != 6 { return 2 }
  y := Alt(b = 6, a = 9)
  if y.b != 6 { return 3 }
  q := m::Node(b = 4, a = 3)
  if q.b != 4 { return 5 }
  35 + m::own()
}
