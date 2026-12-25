- **A by-value parameter is a method's receiver** (#2276, Type System §4.5, MOD-3): `h.get()` for
  `get(h : ptr(H))` is accepted where `h` is a by-value, `in` or `in out` parameter or a field of one; `check`
  refused it as "type mismatch". A `ptr(mut H)` slot still refuses an `in` receiver, now as "immutable binding".
  A receiver of another brand, or one behind a pointer, is still refused; so are a longer chain of fields, an enum
  field, a struct field of one word, a union and a `bool`, and any receiver in a function that binds a local with
  the method's name, which are valid but not lowered yet (#2425).
- **wasm runs the last expression of a function without a result** (#2276, #2306): a call or an `if` with no value
  there was dropped with its writes, or gave an invalid module. A `match` whose arms leave no value, there or as a
  statement, runs its arm (of #2311).
- **`ptr(h)` of a struct parameter on aarch64 and riscv64** (#553, Memory §5.3) is the struct's address; it was the
  address of the slot that holds it, and the callee read the pointer as the first field.
