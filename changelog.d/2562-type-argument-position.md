- **An argument of a generic call is checked against the function the call names (#2562).** `vec::free(u64,
  nope)` with an undeclared `nope` was accepted, because another module's generic `free` has a type
  parameter at that position.
