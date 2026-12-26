- **A method of `Result` can be called on a function's result** (#1994, Functions §1.4 and §2.4).
  `find(k).unwrap()` and `find(k).expect("…")`, with `find` returning a `Result(T, E)`, were refused with
  "can't infer all its type arguments here" unless the result was bound to a name first. The same holds
  for every generic method with two or three type parameters.
  Three shapes stay refused, now at the call: a payload struct or enum in a function the shared IR does not
  build, a payload type named like a type parameter of the method, and a type name that two modules declare.
  A payload of eight words or more is refused there too where the method's result is bound to a name.
- **A `match` on an enum parameter or an array element reads a payload of any width** (#1992, Control Flow §5).
  In a function left to the legacy x86_64 emitter, `match self` over a `Result(W, u8)` with a `W` of five words
  overwrote locals of the function, or crashed the compiler.
