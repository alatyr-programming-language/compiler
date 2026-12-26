- **Codegen (x86_64): a store through a pointer to a struct with fields narrower than a word writes the
  field's own bytes** (#1790). `p.f = v` stored a whole word at the field's word index, over another field
  or past the object. A `mut` module global of such a struct now has the same layout (Types §6.1) for a
  direct access, a copy of it and a pointer to it, so each sees what the others wrote; before, a read
  through a pointer, `in out G` and `t := G` answered other fields. A struct that a global holds inside an
  array or another struct keeps its former layout.
