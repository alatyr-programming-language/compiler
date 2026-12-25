- **A generic called inside a generic at a type built from the outer parameter has one instance per argument** (#1851,
  Comptime §3.4). `size_of(Box(T))`, `inner(ptr(T))` or `inner((T, u64))` in a generic body called one shared instance
  spelled with the parameter itself, laid out as if it were one word: `size_of(Box(T))` at a two-word struct answered 16
  for 24 on x86_64, without a diagnostic. A generic that calls itself at an ever larger type is now refused where it writes
  that type, 32 levels deeper than any the program writes out. A type
  parameter given a nested tuple or an array is refused where it is passed on to another generic; it ended in an
  undefined symbol.
