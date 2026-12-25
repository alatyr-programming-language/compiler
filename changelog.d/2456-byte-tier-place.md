- **A struct with fields narrower than a word is stored through a pointer at each field's own width** on
  x86_64 (#2456, Types §6.1). `p.z = v` and `p.x = v` on such a struct wrote a whole word at another
  field's place, which changed the neighbouring fields or crashed the program (#1790). Still wrong: such a
  store in a function that the shared IR does not build. PATCH.
