- **A loop used as a value gives its `break` value whole, and its body is a scope of its own** (#2193, #2245,
  #2246, #2049). A struct, an enum or a `str` leaves the loop complete, from a call, a local, an element, a
  value `if`, or a labelled `break` out of a nested loop. A local declared in the loop's body has its own
  storage and type, even when a local, a parameter or a constant outside has its name. A function, a generic
  instance or a literal used only in a `break` value, in the loop's body, or in the place of a field store is
  emitted. A `defer` uses the names in reach where it stands, also when the block is left where another local or
  a payload has that name. Before, most such programs failed at the linker, and some answered a wrong value.
  What the shared IR does not build yet (a value `match` of structs, a `str` field, a slice, a struct beside
  an `f64` local) is refused at its line on x86_64.
