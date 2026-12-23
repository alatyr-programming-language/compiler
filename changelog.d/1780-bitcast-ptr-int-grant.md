- A `bitcast` between a pointer and an integer, in either direction, is now refused with a located
  diagnostic outside an `unchecked` grant (Memory §4.5); a grant covers the expression it is written on.
  `unchecked bitcast(usize, p)` and `unchecked { … }` stay well-formed. Newly rejecting a program the spec
  declares invalid is a PATCH.
