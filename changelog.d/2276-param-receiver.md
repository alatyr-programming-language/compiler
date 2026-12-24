- **A by-value parameter is a method's receiver** (#2276, Type System §4.5, MOD-3): `h.get()` for
  `get(h : ptr(H))` is accepted where `h` is a by-value, `in` or `in out` parameter or a field of one; `check`
  refused it as "type mismatch". A `ptr(mut H)` slot still refuses an `in` receiver, now as "immutable binding".
  A receiver of another brand, or one behind a pointer, is still refused.
- **wasm runs the last expression of a function without a result** (#2276, #2306): a call or an `if` with no value
  there was dropped with its writes, or gave an invalid module.
