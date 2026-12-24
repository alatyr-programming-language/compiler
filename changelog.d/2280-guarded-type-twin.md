- **A type declared twice under complementary `when` guards has the layout of its active declaration** (#2280,
  Comptime §9.2). With the excluded declaration first, a field read through a pointer used that declaration's
  offsets on every backend, a constructor refused a field only the active one has, and `check` judged the pins by the
  excluded `@repr`: it refused a valid pin or accepted one that does not fit. An excluded declaration
  beside an active one of its name in the same module now leaves the program before any name is looked up, in `check`
  and on every backend.
