- A method call infers its type argument from a receiver that is a struct field, a copy of one, a `match`
  payload, or the variable of a `for` over an array, and from a type written with a path or an alias. Such
  calls were refused, or stored narrow elements at the wrong stride (#1402, #1163).
