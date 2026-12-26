- On x86_64 a call through a function-typed parameter of a generic links when its result is a struct
  (`f : fn(T) -> T` at a struct `T`): it called a function named like the parameter (#2531, Functions §1.5).
