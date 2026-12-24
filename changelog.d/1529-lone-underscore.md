- **The lone `_` is no longer accepted as a name** (#1529, Grammar §2.2, SYN-9). Reading it, and using it
  as a parameter, loop variable, typed binding, projection target, member or module-scope name, is a
  located refusal. The discard `_ := expr` and the wildcard pattern are unchanged.
