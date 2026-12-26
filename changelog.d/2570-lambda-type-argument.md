- **A local lambda may pass a primitive type to a generic function (#2570).** A lambda with
  `pick(u64, x)` in its body was refused as `unbound name`: the type's name was taken for a captured
  one.
