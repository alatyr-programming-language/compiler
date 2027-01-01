- On x86_64 calls through the function-typed parameter of a generic, in `option::map`, `result::and_then` and their
  kin too, are right in many shapes that take or answer an enum, an `Option` or a `Result` and crashed or answered a
  wrong value (#2531, Functions §1.5). As before: a generic that itself answers an enum of the program, one that
  holds another, or more than 7 words; and a call that answers a struct, which does not link.
