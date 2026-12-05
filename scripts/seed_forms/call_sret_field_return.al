## Seed-forms row `call_sret_field_return` (#1813, state `seed`): a field read straight off a call whose
## struct result is eight words or more (legacy x86_64 returns it through the hidden pointer,
## `fn_returns_sret`), as the value of a `return`, is emitted by the legacy path as the constant 0 and
## the call is never made, so `pick(42)` answers 0, not 42. The tree builds such a function from the
## shared IR and answers 42. Due 42. Workaround: src/lower_layout.al:standard_type_byte_size and
## :layout_type_size_bytes bind the `enum_layout` result before reading its `size`.
W := struct { a : u64, b : u64, c : u64, d : u64, e : u64, f : u64, g : u64, h : u64, i : u64, j : u64 }
wide := fn(x : u64) -> W {
  W(a = 1, b = 2, c = 3, d = 4, e = 5, f = 6, g = 7, h = 8, i = 9, j = x)
}
pick := fn(k : u64) -> u64 {
  if k > 0 { return wide(k).j }
  0
}
main := fn() -> u64 { pick(42) }
