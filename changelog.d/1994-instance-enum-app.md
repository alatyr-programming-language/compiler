- On x86_64, the shared IR now builds a generic instance whose parameters or result apply a generic enum
  to its type parameters (`unwrap_or := fn(T : type, o : Option(T), d : T) -> T`, `Result(T, E)`) at
  built-in scalar type arguments, and an IR-built caller calls it in the plain aggregate convention.
  The emitted values are unchanged. PATCH.
