- **`alatyr aarch64-ir` builds a call by argument names, a call that omits its allocator, and the `at` and
  `index_set` operators (#2576).** A function with one of these was refused. The arguments run in the order written.
  Two forms stay refused, at the place of the call or the operator: a call that leaves out arguments where more than
  one function of the name may be the one it calls, such as a method that two types of a module have; and a call that
  takes a default whose names the calling function may read otherwise (#2422).
