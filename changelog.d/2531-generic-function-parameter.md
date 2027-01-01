- On x86_64 a generic that calls its function-typed parameter for an `Option` or a `Result` and answers the struct
  or the pointer in it (`match f(v) { Some(q) => { q }; None => { v } }`) no longer crashes or answers a wrong value
  (#2531, Functions §1.5). A call through such a parameter that answers a struct itself still does not link.
