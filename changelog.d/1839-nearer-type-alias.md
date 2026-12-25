- **A type alias in the program wins over another module's type of the same name** (#1839, Modules §3).
  `Node := Leaf` in the root, beside a struct `Node` in an unrelated module, was read with that module's
  layout on every backend (4 for 42), or refused as ambiguous when two modules declared one. A struct
  literal through an alias now binds its fields by name too (Types §9.3): `Node(a = 9, b = 5)` kept the
  written order, so `b` read 9. The name of a projection
  (`(Node) := n`, Modules §4.1.1) and a head written from the module (`x::Node` in `a` is `a::x::Node`,
  Declarations §5) are resolved the same way, and a field an alias literal leaves out takes its default.
  A brand re-exported under a new name (`Key := n::Id`) works as the brand it names. Below a `module <name>`
  line a type name is looked up in that line's module, then in the file's.
