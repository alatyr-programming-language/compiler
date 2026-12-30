- **A closure keeps the value a captured variable had where the closure was built** (Memory §6.1, §6.4, #2598).
  A captured variable was read, by its name, at each call: a later assignment changed it, and an inner scope or
  the function the closure was handed to could put another variable in its place. A call of a capturing closure
  inside a `match` arm, a struct, enum or array literal, a value `loop`, a `bitcast` or the index of an
  assigned element passed no captures at all. A lambda that read an outer variable only inside a `loop`, `if` or
  `match` used as a value did not capture it. All of these gave a wrong value with no diagnostic.
- **A closure's name follows its scope** (Declarations §6.1, #2598). A `match` payload, a `for` variable or a local
  of another block with the closure's name is no longer taken for the closure and refused as "used as a VALUE".
  That refusal now shows the line of the use. Where such a variable is read and a further declaration of the same
  name may have taken its slot (#432), the program is refused at that declaration, on every target; this includes
  some programs main answers right. The same holds for a variable of the closure's body that has the name of a
  captured one.
- **A name inside a type argument is no capture, at any depth** (Memory §6.1, #2570, #2598), also where a named
  call writes it (`pick(T = u64, a = 2)`). A closure with `size(Slice(u8))` or `f([u64; 3], a)` in it was refused
  with "unbound name", or gave a wrong value.
- **Capturing a variable that has no value yet is refused where the closure is built** ("unbound name", Types
  §9.4, #2598), even when it is assigned before the first call: the capture reads it there.
- **A captured name declared again with another layout is refused** (#432, #2598). A variable's place is still
  found by its name, so `s := S(...)`, captured, then `s : u64 = 3` and `f(s)` answered a wrong value. The further
  declaration is now refused when it is read in a function that also uses the closure and its layout is another
  one, or cannot be told, which the message then says ("may have another layout"): a pointer, an enum without
  payloads, a slice expression, two different named types, the result of `deref`, of `?`, of a value `match` or of
  a generic function, and the payload of an enum whose type arguments are not written. A struct with the name of a
  captured integer is refused read or not. Some programs main answers right are refused too: rename the inner
  variable. The same layout, however it is written, is not refused.
- **A captured scalar keeps its type** (#2598). A captured `c := 5.0`, a captured `f64` parameter and an alias of
  `f64` were read as an integer, and a captured integer parameter lost its width on aarch64 and riscv64.
- **A closure given to a function whose name another module has too** (#2598) is checked and copied for against the
  function the call reaches, no longer against the first one of that name.
- **A closure whose only capture stands in a value `if` with statements can no longer be handed to a function**
  (#2598). The capture was not seen, so the closure passed as a non-capturing one.
