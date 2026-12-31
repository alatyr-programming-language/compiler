- **`alatyr aarch64-ir` builds a call by argument names, a call that omits its allocator, and the `at` and
  `index_set` operators (#2576).** A function with one of these was refused. The arguments run in the order written.
  A method that several types of a module have is chosen by the type of the receiver. Two forms are refused, at the
  place of the call or the operator: a call of a name with several functions, one of which could take it with its
  allocator left out, where the type of the first argument does not settle which one is called; and a call that takes
  a default whose names the calling function may read otherwise (#2422). In a function with
  a local named like a module-level value (#432), some calls of the first form are refused that build when the local
  has another name.
