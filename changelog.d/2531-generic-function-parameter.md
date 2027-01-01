- On x86_64 a call through a function-typed parameter of a generic links when its result is a struct of
  word-sized scalar fields (`f : fn(T) -> T` at such a `T`): it called a function named like the parameter
  (#2531, Functions §1.5). It still does not link when a generic the legacy emitter builds may reach the call.
