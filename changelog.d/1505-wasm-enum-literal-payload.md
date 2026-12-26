- On wasm an enum literal with a struct payload, passed as an argument (`f(Option(S).Some(S(…)))`), carries
  the payload; the callee read a field of it as the variant and ran no `match` arm, without a diagnostic.
  A field read of such a payload binding still traps there (#1505, Control Flow §5.3). PATCH.
