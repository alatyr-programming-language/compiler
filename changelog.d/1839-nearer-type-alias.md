- **A type alias in the program wins over another module's type of the same name** (#1839, Modules §3).
  `Node := Leaf` in the root, beside a struct `Node` in an unrelated module, was read with that module's
  layout on every backend (4 for 42), or refused as ambiguous when two modules declared one. A struct
  literal through an alias now binds its fields by name too (Types §9.3): `Node(a = 9, b = 5)` kept the
  written order, so `b` read 9.
