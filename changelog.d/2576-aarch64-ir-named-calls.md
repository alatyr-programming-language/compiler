- **`alatyr aarch64-ir` builds a call by argument names, a call that omits its allocator, and the `at` and
  `index_set` operators (#2576).** A function with one of these was refused. The arguments run in the order written,
  and the callee is the one the calling module names. A call that takes a default is refused, with its place, when
  the default reads a name that the calling function may read otherwise (#2422).
