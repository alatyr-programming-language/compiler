- An omitted argument's default reads the names of the module that declares the function, also where the
  caller, or a local of it, has the same name for something else (Functions §5.1, §8). It took the caller's
  constant, function or local, a wrong value (#2422).
- A default that takes the whole value of a module's struct, enum or array is refused at the call that
  omits the argument, unless it is a `mut` struct or array. It read wrong memory (#2422).
- `S(b = 2, a = 4)` calls the function `S` of its module in parameter order, also where another module
  declares a struct `S`, and as a default (Functions §5.2, #2422).
