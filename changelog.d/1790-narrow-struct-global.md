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
  An `out` / `in out` argument is the address of the place itself, at any depth (`f(g[1])`, `f(g[1].s)`,
  `f(p.xs[1])`), or it is refused with its line; before, the first word of the value could be passed as the
  address. The same places passed by value (`f(g[1])`, `f(xs[1].s)`) are a copy. `deref(p) = v` moves exactly the
  bytes of the struct from every kind of value, `return v.w.s` returns the struct, and an `f32` field of a
  struct with narrow fields, `@packed` ones included, reads back what was stored.
  An array of narrow structs in a module global, or in a field of a struct of whole words, is refused as an array
  argument: its elements lie at another distance than an array parameter reads them.
  A whole struct stored to a field or element at any depth (`x.xs[i] = S(…)`, `g[1].s = mk()`) moves exactly its
  own bytes, and `q := ptr(mut g)`, `ptr(mut x.s)` and `ptr(mut xs[i])` are pointers to the struct, so `q.f = v`
  stores through them. The struct read out of such a place (`c := x.xs[1]`, `Some(x.s)`, a branch value, `return
  g.s`, `for e in v` over a parameter) comes whole. In a variant of several values each value has the one word its
  match arm reads, and a struct that fits it is bound with its fields; before, a value after an empty or a long
  struct was read from another word, and the fields read 0.
  A field `xs : [u8; N]` of such a struct is read and stored through a pointer at its own bytes, in a global and in a
  local; it was reached at the word offset, over another field or past the object. An enum stored two or more
  structs down (`G.w.s = Some(9)`) keeps its payload in a global. A store evaluates its place before its value
  (Memory §1.6), a scalar's too (`g[f()].s = h()`), and checks the index of the element it stores after the value
  (Types §6.4). A whole array stored to a field through a pointer or an `in out`
  parameter (`p.xs = [1, 2]`) is refused with its line; it wrote one zero word, for a short array over what follows
  it. An element of a view of such structs (`f(v[1])`, `f(b.v[i])`) is bound as an `out` / `in out`
  argument; `f(deref(p)[1])` is refused with its line. A view `G[lo..hi]` of a global array of structs or enums
  points at the elements, where it read the first one as an address; it is refused with its line when the
  elements are narrow and the global keeps them further apart than a view steps.
