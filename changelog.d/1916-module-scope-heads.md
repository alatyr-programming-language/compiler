- **A `::` path starts from the innermost scope that binds its first name (#1916).** Inside a module, its
  child and sibling modules are named directly in a call, a type and an integer constant: `child::run()`,
  `vec::P`, `vec::N`. A nearer module wins over a top-level one of the same name in a call; aarch64, riscv64
  and wasm silently took the top-level one (#1752), and now trap where two functions of one name would share a
  label (#41). The call's arguments are checked against the function it calls. Being in scope does not widen
  visibility: a private function behind such a head is refused with a message that says so. Generic calls,
  `str` and `bool` constants and constant initializers beside a top-level module of the same name still read
  the top-level one.
