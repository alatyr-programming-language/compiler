- **Codegen (x86_64): a store through a pointer to a struct with fields narrower than a word writes the
  field's own bytes** (#1790). `p.f = v` stored a whole word at the field's word index, over another field
  or past the object. A `mut` module global of such a struct now has the same layout (Types §6.1) for a
  direct access, a copy of it and a pointer to it, so each sees what the others wrote; before, a read
  through a pointer, `in out G` and `t := G` answered other fields. A global that holds the struct in an
  array, in another struct or in an enum payload has it at that layout too, `f32` fields included.
  Such a struct as a field of a struct of whole words (`T(k = 1, s = G)`) is read and stored at the same byte
  layout, `t.s.f`, `mk().s.f`, `xs[i].s.f` and `p.s.f`; before, every field after the first answered another
  value. `p.s = G` copies the whole struct instead of its first word, and `p.s.f = v` through a pointer
  parameter compiles.
  A struct field of such a global (`x := G.s`, a payload, `f(G.s)`, an `in out` argument) is copied from or
  bound at its own place, and `v.xs[i].f` of an array field reads and stores the element's own bytes. A
  module global of an enum whose variant holds a struct of more than one word beside another value is refused
  with its line: the arm would bind other words.
