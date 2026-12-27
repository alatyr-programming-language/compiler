- **A closure keeps the value a captured variable had where the closure was built** (Memory §6.1, #2598). A
  captured variable was read, by its name, at each call: a later assignment changed it, and an inner scope or
  the function the closure was handed to could put another variable in its place. A call of a capturing closure
  inside a `match` arm, a struct, enum or array literal, a value `loop`, a `bitcast` or the index of an
  assigned element passed no captures at all. All of these gave a wrong value with no diagnostic.
