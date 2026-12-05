## Seed-forms row `call_sret_field_return` (#2030, state `seed`): a field read straight off a call whose
## struct result is eight words or more (legacy x86_64 returns it through the hidden pointer,
## `fn_returns_sret`), unbound, in any expression position: `return f().x`, `if f().x == k`,
## `y := f().x`, `f().x + 1`. The legacy emitter makes no call and reads the field as 0. The frozen seed
## emits all of the compiler through that path, so `pick(42)` below answers 0 under the seed, not 42.
## The tree answers 42 only because it builds `pick` from the shared IR (#1813). A function the tree
## still emits through the legacy path gets 0 in the same positions (#2030). So write the bound form
## everywhere (`r := f() ; r.x`). Due 42. Workaround: src/lower_layout.al:standard_type_byte_size and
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
