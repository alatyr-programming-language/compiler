- A variant constructor written through an unapplied type-function is now refused with the located
  Comptime §3.3 (CT-15) diagnostic in the remaining positions that give it no slot: when its arguments
  leave a type argument undetermined (`x := Result.Ok(5)`), at a generic callee's parameter whose type
  names a type parameter the call does not write (`id(Option.None)`), in a module-level inferred binding
  (`G := Option.None`), in an `if` or `match` arm whose value feeds an unslotted position, and as the
  argument of another unslotted constructor. Writing the type arguments stays well-formed. PATCH.
