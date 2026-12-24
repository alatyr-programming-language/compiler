- **A binding annotated with one generic instance no longer takes a value of another** (#1657,
  Declarations §3.1, Types §4.1). `o : Option(u8) = mk()` with `mk() -> Option(u64)` was accepted and ran
  to a truncated value; it is now a `type mismatch` at the binding, for a direct call, a local and a variant.
