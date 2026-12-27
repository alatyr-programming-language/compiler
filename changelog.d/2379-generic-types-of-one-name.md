- Two modules may declare a generic type of one name and a function of one name on it: `v.id()` runs the
  one on the type of `v`, and `b::id(v)` the one of `b` (Functions §1.4, Modules §4.1). Both ran the one
  declared last, a wrong value (#2379).
- A nearer parameter, local, alias, import or callable function keeps the call with the resolvers, including
  omitted defaults, so the receiver's generic does not hide a nearer binding (#2379).
