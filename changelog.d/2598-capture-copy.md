- **A closure keeps the value a captured variable had where the closure was built** (Memory §6.1, §6.4, #2598).
  A captured variable was read, by its name, at each call: a later assignment changed it, and an inner scope or
  the function the closure was handed to could put another variable in its place. A call of a capturing closure
  inside a `match` arm, a struct, enum or array literal, a value `loop`, a `bitcast` or the index of an
  assigned element passed no captures at all. A lambda that read an outer variable only inside a `loop`, `if` or
  `match` used as a value did not capture it. All of these gave a wrong value with no diagnostic.
- **A closure's name follows its scope** (Declarations §6.1, #2598). A `match` payload, a `for` variable or a local
  of another block with the closure's name is no longer taken for the closure and refused as "used as a VALUE".
  That refusal now shows the line of the use. Where such a variable is read behind a further declaration of the same
  name that takes its slot (#432), the program is refused at that declaration, on every target. The same holds for a
  variable of the closure's body that has the name of a captured one.
- **A name inside a type argument is no capture, at any depth** (Memory §6.1, #2570, #2598). A closure with
  `size(Slice(u8))` or `f([u64; 3], a)` in it was refused with "unbound name", or gave a wrong value.
- **Capturing a variable that has no value yet is refused where the closure is built** ("unbound name", Types
  §9.4, #2598), even when it is assigned before the first call: the capture reads it there.
