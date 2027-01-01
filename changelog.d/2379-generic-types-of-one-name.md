- Two modules may declare a generic type of one name and a function of one name on it: `v.id()` runs the
  one on the type of `v`, and `b::id(v)` the one of `b` (Functions §1.4, Modules §4.1). Both ran the one
  declared last, a wrong value (#2379).
- A nearer parameter, local, function, alias or import of that name keeps the call, also where it cannot take
  the arguments: the call is then the same error as without the generic (Declarations §6.1, #2379).
