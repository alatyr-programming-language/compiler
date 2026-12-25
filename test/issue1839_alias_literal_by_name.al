## #1839 / Types §9.3, Modules §4.1 — a struct literal through a type alias binds each field by its name, in
## any order, as the aliased struct's own literal does. `Node(a = 9, b = 5)` kept the written order, so `b`
## read 9 on every backend. The same names in two modules of one file: `issue1839_module_line_scope`.
## expect: run 42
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
  42
}
