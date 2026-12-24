- **A method of `Result` can be called on a function's result** (#1994, Functions §1.4 and §2.4).
  `find(k).unwrap()` and `find(k).expect("…")`, with `find` returning a `Result(T, E)`, were refused with
  "can't infer all its type arguments here" unless the result was bound to a name first. The same holds
  for every generic method with two or three type parameters.
