- The shared IR now treats a module-global `mut` struct as a place, `addr @G` plus the field offset
  (#1639; Memory §1.6, Functions §2.3). It is bound whole to an `in out` parameter, a field of it to an
  `in out` scalar parameter, its fields are read and written in place, and it is read whole as a
  snapshot. Only a struct global the data emitters lay out one word per field is taken (a struct
  literal of foldable words, `lower_layout::global_word_struct_cells`, with a WORD-tier struct of scalar
  fields, narrow ones included); every selector addresses such a global. On x86_64 this fixes #1639's
  program, where the call wrote elsewhere and the global kept its old value (1 where 42 was due), and
  the module-global field of #1696 (139). Binding a global with a narrow or nested field to an `in out`
  parameter stays legacy and still loses the write (#2023). wasm keeps a caller of an `in out` scalar
  on its legacy path (#1692).
