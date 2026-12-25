- x86_64: a struct or enum passed by value straight from `deref(<call>)`, `f(deref(at(p, i)))`, or from
  `unchecked deref(p)` reaches the callee whole, as a copy made when the argument is evaluated. The first
  word was passed as its address and the program crashed (#1345).
