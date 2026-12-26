- **Codegen: an `out` or `in out` parameter of an `@abi(c)` function is its caller's place** (#1992). On x86_64
  a struct passed so was copied like an `in` one, so the caller kept its old value (7 for 28); it is now
  passed by address (Functions §4.1) on both sides of the call.
