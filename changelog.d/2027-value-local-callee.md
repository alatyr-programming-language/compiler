- **A call through a local that holds a plain value is refused wherever the local is bound** (#2027,
  Declarations §5, §6.1). A `u64` named like a module function and bound in a block, a `for`, a value
  `loop`, a lambda or a selected `comptime if` branch was called as that function, or crashed at run.
