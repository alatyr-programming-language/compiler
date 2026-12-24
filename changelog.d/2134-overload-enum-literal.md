- **An overload set called with an enum literal picks the member that takes the enum** (#2134, Functions
  §1.4, FN-7). `tag(u64, E.One(7))` ran the last-declared member of a generic set and gave a wrong value,
  and `tag(E.One(7))` of a concrete set did not link.
