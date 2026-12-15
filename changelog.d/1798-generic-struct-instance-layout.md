- **The shared IR lays out a generic struct instance in a plain function (#1798, epic #1992).** An
  instance such as `Pair(u64)` or `Box(S)` used as a parameter, a local, a literal or a field was refused
  by the IR builder, so the function stayed on the legacy x86_64 emitter, where `deref(b.p)` through a
  `ptr(T)` field of `Box(S)` answered 36 for 42. The builder now types each field through the
  instance's type arguments (Types §5/§6) and takes an instance whose fields are all 8-byte integer or
  pointer words. Such functions are built by the shared IR on every backend. Narrower, float, array and
  aggregate fields, and generic struct results, are later slices.
