- **A store through `ptr(mut T)` to a type narrower than a word writes only that type's bytes (#549).** For
  an unsigned `T` or `bool`, on x86_64: it used to write a whole word over the neighbours of the target. A
  signed `T` still does.
