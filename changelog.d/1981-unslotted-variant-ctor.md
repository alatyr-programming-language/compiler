- A variant constructor written through an unapplied type-function with no arguments, `Option.None`,
  is now refused with a located diagnostic naming the type-function where no slot gives it a type: an
  inferred binding (`a := Option.None`), an operator's operand (`o == Option.None`), a `match`
  scrutinee, or an argument to an overload set (Comptime §3.3, CT-15). It used to pass check. Write the
  type arguments, `Option(u64).None`, or annotate the binding. PATCH.
