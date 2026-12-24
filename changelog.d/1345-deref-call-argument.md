- x86_64: a struct or enum passed by value straight from `deref(<call>)`, `f(deref(at(p, i)))`, reaches
  the callee whole. The first word was passed as its address and the program crashed (#1345).
